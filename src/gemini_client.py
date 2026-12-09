"""AgriSmart AI - Google Gemini Cloud LLM Provider.

Uses the official google-genai SDK to interface with Gemini models (e.g. gemini-2.5-flash).
Adheres strictly to security rules: API keys are never printed, logged, or exposed.
"""
from __future__ import annotations

import logging
import re
import time
from typing import Any

from google import genai
from google.genai import errors, types

logger = logging.getLogger(__name__)


def sanitize_api_key_from_text(text: str) -> str:
    """Ensure no API key or sensitive token is present in error messages or logs."""
    if not text:
        return ""
    # Strip URL query parameters like ?key=AIza... or key=AQ...
    text = re.sub(r"(?:key|api_key|token)=([A-Za-z0-9_\-\.]{10,})", r"key=***REDACTED***", text, flags=re.IGNORECASE)
    # Strip Google API key patterns
    text = re.sub(r"\bAIza[0-9A-Za-z-_]{35}\b", "***REDACTED_API_KEY***", text)
    text = re.sub(r"\bAQ\.[A-Za-z0-9_\-]{30,}\b", "***REDACTED_API_KEY***", text)
    return text


def extract_retry_after(exc: Exception) -> float | None:
    """
    Extract retry-after delay in seconds from exception attributes, response headers,
    or exception message text. Returns None if no delay is found.
    """
    # 1. Direct attribute on exception
    for attr in ("retry_after", "retry_delay"):
        val = getattr(exc, attr, None)
        if val is not None:
            try:
                return max(0.0, float(val))
            except (ValueError, TypeError):
                pass

    # 2. HTTP response headers
    resp = getattr(exc, "response", None)
    headers = getattr(resp, "headers", None) or getattr(exc, "headers", None)
    if headers and hasattr(headers, "get"):
        val = headers.get("Retry-After") or headers.get("retry-after")
        if val:
            try:
                return max(0.0, float(val))
            except (ValueError, TypeError):
                pass

    # 3. Cause or original_error chaining
    orig = getattr(exc, "original_error", None) or getattr(exc, "__cause__", None)
    if orig and orig is not exc:
        delay = extract_retry_after(orig)
        if delay is not None:
            return delay

    # 4. Message regex search (e.g. 'Retry-After: 4', 'retry after 5.5s', 'retry in 3s')
    msg = str(exc)
    match = re.search(
        r"(?:retry[-_ ]after|retry in|try again in)\s*[:=]?\s*([0-9]+(?:\.[0-9]+)?)\s*s?",
        msg,
        re.IGNORECASE,
    )
    if match:
        try:
            return max(0.0, float(match.group(1)))
        except (ValueError, TypeError):
            pass

    return None


def calculate_backoff_delay(
    attempt: int,
    exc: Exception | None = None,
    initial_backoff: float = 1.0,
    backoff_factor: float = 2.0,
    max_backoff: float = 10.0,
) -> float:
    """
    Compute bounded exponential backoff delay, respecting Retry-After if present.
    Delay is strictly clamped between 0.0 and max_backoff.
    """
    if exc is not None:
        retry_after = extract_retry_after(exc)
        if retry_after is not None and retry_after > 0:
            return min(max_backoff, max(0.1, retry_after))

    delay = initial_backoff * (backoff_factor ** max(0, attempt - 1))
    return min(max_backoff, max(0.0, delay))


# --- Typed Gemini Exceptions ------------------------------------------------
class GeminiError(Exception):
    """Base exception for all Gemini provider errors."""
    retryable: bool = False

    def __init__(self, message: str, original_error: Exception | None = None):
        sanitized = sanitize_api_key_from_text(message)
        super().__init__(sanitized)
        self.original_error = original_error


class GeminiKeyMissingError(GeminiError):
    """Raised when GEMINI_API_KEY is missing or empty."""
    retryable: bool = False


class GeminiAuthError(GeminiError):
    """Raised on authentication or permission errors (401, 403, invalid key)."""
    retryable: bool = False


class GeminiNotFoundError(GeminiError):
    """Raised when model is not found or deprecated (404)."""
    retryable: bool = False


class GeminiQuotaError(GeminiError):
    """Raised when quota is exceeded or rate-limited (429 RESOURCE_EXHAUSTED)."""
    def __init__(self, message: str, original_error: Exception | None = None, retryable: bool = True):
        super().__init__(message, original_error=original_error)
        msg_lower = self.args[0].lower() if self.args else ""
        # Non-retryable if daily limit, zero quota, or credit exhausted
        if any(term in msg_lower for term in ("daily", "limit is 0", "credit", "per day")):
            self.retryable = False
        else:
            self.retryable = retryable


class GeminiTimeoutError(GeminiError):
    """Raised when a request exceeds the configured timeout."""
    retryable: bool = True


class GeminiUnavailableError(GeminiError):
    """Raised on 503 service unavailable or 500 server errors."""
    retryable: bool = True


class GeminiNetworkError(GeminiError):
    """Raised on network connectivity or DNS failure."""
    retryable: bool = True


def is_retryable_gemini_error(exc: Exception) -> bool:
    """
    Determine if an exception represents a transient, retryable Gemini error.
    Non-retryable: auth errors, model not found, missing API key, permanent daily quota.
    Retryable: 503 unavailable, 500 internal, rate-limit 429, timeouts, network drops.
    """
    if hasattr(exc, "retryable"):
        return bool(getattr(exc, "retryable"))
    if isinstance(exc, (GeminiAuthError, GeminiNotFoundError, GeminiKeyMissingError)):
        return False
    if isinstance(exc, (GeminiUnavailableError, GeminiTimeoutError, GeminiNetworkError)):
        return True
    if isinstance(exc, GeminiQuotaError):
        msg = str(exc).lower()
        return not any(term in msg for term in ("daily", "limit is 0", "credit", "per day"))

    # Also inspect SDK errors or standard exceptions
    if isinstance(exc, errors.ClientError):
        code = getattr(exc, "code", None) or getattr(exc, "status_code", 400)
        if code in (401, 403, 404):
            return False
        if code == 429:
            msg = str(exc).lower()
            return not any(term in msg for term in ("daily", "limit is 0", "credit", "per day"))
        return False
    if isinstance(exc, errors.ServerError):
        return True
    if isinstance(exc, (TimeoutError, ConnectionError, OSError)):
        return True

    msg = str(exc).lower()
    if any(k in msg for k in ("503", "500", "502", "504", "unavailable", "overloaded", "high demand", "deadline", "timeout", "connection refused", "connection reset")):
        return True
    return False


class GeminiClient:
    """Modular Gemini Client using Google's official Python SDK (google-genai)."""

    def __init__(
        self,
        api_key: str | None = None,
        model: str = "gemini-3.5-flash-lite",
        timeout: float = 30.0,
        max_retries: int = 3,
        initial_backoff: float = 1.0,
        backoff_factor: float = 2.0,
        max_backoff: float = 10.0,
    ):
        self.api_key = (api_key or "").strip()
        self.model = model or "gemini-3.5-flash-lite"
        self.timeout = timeout
        self.max_retries = max_retries
        self.initial_backoff = initial_backoff
        self.backoff_factor = backoff_factor
        self.max_backoff = max_backoff
        self._client: genai.Client | None = None
        self._last_test_result: tuple[bool, str] | None = None

    @property
    def is_configured(self) -> bool:
        """True if an API key is present."""
        return bool(self.api_key)

    def _get_client(self) -> genai.Client:
        if not self.is_configured:
            raise GeminiKeyMissingError("Gemini API key is not configured. Set GEMINI_API_KEY in .env.")
        if self._client is None:
            # Set attempts=1 so the Google SDK does NOT perform duplicate retries under our loop
            http_options = types.HttpOptions(
                timeout=int(self.timeout * 1000),
                retry_options=types.HttpRetryOptions(attempts=1),
            )
            self._client = genai.Client(api_key=self.api_key, http_options=http_options)
        return self._client

    def _translate_exception(self, exc: Exception) -> GeminiError:
        """Translate raw SDK or network exception into typed GeminiError."""
        if isinstance(exc, GeminiError):
            return exc

        msg = sanitize_api_key_from_text(str(exc))

        if isinstance(exc, errors.ClientError):
            code = getattr(exc, "code", None) or getattr(exc, "status_code", 400)
            if code == 404 or "404" in msg or "not found" in msg.lower():
                return GeminiNotFoundError(
                    f"Gemini model '{self.model}' not found or deprecated: {msg}",
                    original_error=exc,
                )
            if code in (401, 403) or "invalid" in msg.lower() or "auth" in msg.lower() or "permission" in msg.lower():
                return GeminiAuthError(
                    f"Gemini authentication failed (HTTP {code}): {msg}",
                    original_error=exc,
                )
            if code == 429 or "quota" in msg.lower() or "resource_exhausted" in msg.lower():
                return GeminiQuotaError(
                    f"Gemini quota exceeded (HTTP 429): {msg}",
                    original_error=exc,
                )
            return GeminiError(f"Gemini client error (HTTP {code}): {msg}", original_error=exc)

        if isinstance(exc, errors.ServerError):
            code = getattr(exc, "code", None) or getattr(exc, "status_code", 500)
            return GeminiUnavailableError(
                f"Gemini server unavailable (HTTP {code}): {msg}",
                original_error=exc,
            )

        if isinstance(exc, errors.APIError):
            if "quota" in msg.lower() or "429" in msg or "resource_exhausted" in msg.lower():
                return GeminiQuotaError(f"Gemini quota exceeded: {msg}", original_error=exc)
            if "timeout" in msg.lower() or "deadline" in msg.lower():
                return GeminiTimeoutError(f"Gemini request timed out: {msg}", original_error=exc)
            if "503" in msg or "unavailable" in msg.lower() or "500" in msg:
                return GeminiUnavailableError(f"Gemini server error: {msg}", original_error=exc)
            return GeminiError(f"Gemini API error: {msg}", original_error=exc)

        if isinstance(exc, TimeoutError):
            return GeminiTimeoutError(
                f"Gemini request timed out after {self.timeout}s",
                original_error=exc,
            )

        if isinstance(exc, (ConnectionError, OSError)):
            return GeminiNetworkError(f"Gemini network connection failed: {msg}", original_error=exc)

        err_lower = msg.lower()
        if "timeout" in err_lower or "deadline" in err_lower:
            return GeminiTimeoutError(f"Gemini request timed out: {msg}", original_error=exc)
        if "network" in err_lower or "connection" in err_lower:
            return GeminiNetworkError(f"Gemini network error: {msg}", original_error=exc)
        if "503" in err_lower or "unavailable" in err_lower:
            return GeminiUnavailableError(f"Gemini server unavailable: {msg}", original_error=exc)

        return GeminiError(f"Gemini unexpected error: {msg}", original_error=exc)

    def generate(
        self,
        prompt: str,
        system_instruction: str | None = None,
        temperature: float = 0.2,
        max_tokens: int = 1024,
        max_retries: int | None = None,
    ) -> str:
        """
        Generate content using the configured Gemini model with bounded exponential backoff.
        Translates raw SDK exceptions into typed GeminiError subclasses.
        """
        if not self.is_configured:
            raise GeminiKeyMissingError("Gemini API key is not configured. Set GEMINI_API_KEY in .env.")

        client = self._get_client()
        config = types.GenerateContentConfig(
            system_instruction=system_instruction or None,
            temperature=temperature,
            max_output_tokens=max_tokens,
        )

        attempts_limit = self.max_retries if max_retries is None else max(1, max_retries)

        for attempt in range(1, attempts_limit + 1):
            try:
                response = client.models.generate_content(
                    model=self.model,
                    contents=prompt,
                    config=config,
                )
                if not response or not response.text:
                    return ""
                return response.text.strip()
            except Exception as raw_exc:
                typed_exc = self._translate_exception(raw_exc)

                # Check if error is transient and more attempts are allowed
                if attempt < attempts_limit and is_retryable_gemini_error(typed_exc):
                    delay = calculate_backoff_delay(
                        attempt=attempt,
                        exc=raw_exc,
                        initial_backoff=self.initial_backoff,
                        backoff_factor=self.backoff_factor,
                        max_backoff=self.max_backoff,
                    )
                    logger.warning(
                        f"Transient Gemini error on attempt {attempt}/{attempts_limit}: "
                        f"[{type(typed_exc).__name__}] {typed_exc}. Retrying in {delay:.2f}s..."
                    )
                    time.sleep(delay)
                    continue

                # Non-retryable error or retries exhausted -> raise typed exception
                raise typed_exc from raw_exc

    def test_connection(self) -> tuple[bool, str]:
        """
        Test connectivity to Gemini.
        Returns (True, "Connected successfully") or (False, "<sanitized error message>").
        Never exposes the API key.
        """
        if not self.is_configured:
            res = (False, "GEMINI_API_KEY is not configured in .env.")
            self._last_test_result = res
            return res
        try:
            _ = self.generate("ping", max_tokens=5, max_retries=1)
            res = (True, "Connected successfully")
            self._last_test_result = res
            return res
        except GeminiError as exc:
            res = (False, str(exc))
            self._last_test_result = res
            return res
        except Exception as exc:
            res = (False, sanitize_api_key_from_text(str(exc)))
            self._last_test_result = res
            return res
