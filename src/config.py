"""AgriSmart AI - central settings for the local LLM + RAG stack.

Everything can be overridden with environment variables so no code edits are needed:
  OLLAMA_HOST, AGRISMART_CHAT_MODEL, AGRISMART_EMBED_MODEL, AGRISMART_TOP_K,
  AGRISMART_MAX_DISTANCE, AGRISMART_NUM_CTX, AGRISMART_NUM_PREDICT, AGRISMART_CHAT_TIMEOUT
"""
from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# Load environment variables: app/.env first, then root .env with override=True so root .env strictly wins
try:
    from dotenv import load_dotenv

    root_env = ROOT / ".env"
    app_env = ROOT / "app" / ".env"
    if app_env.is_file():
        load_dotenv(app_env)
    if root_env.is_file():
        load_dotenv(root_env, override=True)
    else:
        load_dotenv(override=True)
except ImportError:
    pass


def _env_int(name: str, default: int) -> int:
    try:
        return int(os.getenv(name, default))
    except ValueError:
        return default


def _env_float(name: str, default: float) -> float:
    try:
        return float(os.getenv(name, default))
    except ValueError:
        return default


def normalize_host(host: str) -> str:
    """OLLAMA_HOST is often written without a scheme (e.g. '127.0.0.1:11434' or '0.0.0.0')."""
    host = host.strip().rstrip("/")
    if not host.startswith(("http://", "https://")):
        host = "http://" + host
    host = host.replace("//0.0.0.0", "//127.0.0.1")
    if host.count(":") == 1:  # scheme only, no port
        host += ":11434"
    return host


@dataclass(frozen=True)
class Settings:
    # --- Ollama / models -------------------------------------------------
    ollama_host: str = "http://127.0.0.1:11434"
    chat_model: str = "llama3.2:3b"         # installed local model; override via AGRISMART_CHAT_MODEL
    embed_model: str = "nomic-embed-text"
    # nomic-embed-text expects task prefixes; set both to "" for models that do not use them
    embed_doc_prefix: str = "search_document: "
    embed_query_prefix: str = "search_query: "
    keep_alive: str = "5m"                  # how long Ollama keeps a model loaded after a request
    # --- Generation limits (keep VRAM and latency under control) ---------
    num_ctx: int = 4096
    num_predict: int = 512
    temperature: float = 0.2
    chat_timeout: int = 180
    embed_timeout: int = 60
    max_history_messages: int = 6
    max_history_chars: int = 3000
    # --- Knowledge base --------------------------------------------------
    knowledge_dir: Path = ROOT / "data" / "knowledge"
    chroma_dir: Path = ROOT / "chroma_db"
    collection_name: str = "agrismart_knowledge"
    chunk_size: int = 800                   # characters
    chunk_overlap: int = 120
    embed_batch_size: int = 16
    top_k: int = 4
    max_distance: float = 0.65              # cosine distance; larger = less similar. Tune per embedding model.
    max_chunk_chars_in_prompt: int = 1200
    # --- LLM Provider / Cloud configuration ------------------------------
    llm_provider: str = "gemini"            # "gemini" or "ollama"
    gemini_api_key: str = ""
    gemini_model: str = "gemini-3.5-flash-lite"


def load_settings() -> Settings:
    return Settings(
        ollama_host=normalize_host(os.getenv("OLLAMA_HOST", "http://127.0.0.1:11434")),
        chat_model=os.getenv("AGRISMART_CHAT_MODEL", os.getenv("OLLAMA_MODEL", "llama3.2:3b")),
        embed_model=os.getenv("AGRISMART_EMBED_MODEL", "nomic-embed-text"),
        num_ctx=_env_int("AGRISMART_NUM_CTX", 4096),
        num_predict=_env_int("AGRISMART_NUM_PREDICT", 512),
        chat_timeout=_env_int("AGRISMART_CHAT_TIMEOUT", 180),
        top_k=_env_int("AGRISMART_TOP_K", 4),
        max_distance=_env_float("AGRISMART_MAX_DISTANCE", 0.65),
        llm_provider=os.getenv("LLM_PROVIDER", "gemini"),
        gemini_api_key=os.getenv("GEMINI_API_KEY", ""),
        gemini_model=os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite"),
    )
