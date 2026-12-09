"""
AgriSmart AI — Native Mobile RAG Backend API (FastAPI)
Serves the verified Phase 3B BAAI/bge-m3 Dense + Okapi BM25 Hybrid (RRF k=60)
retrieval engine + Gemini LLM generation for the AgriSmart Flutter app.

Read-only over Phase 3B indexes:
  - data/egypt_agricultural_knowledge/phase3b/indexes/bge_m3_dense (12,374 chunks, 1024-dim)
  - data/egypt_agricultural_knowledge/phase3b/indexes/bge_m3_hybrid/bm25_index.pkl

Run with:
  uvicorn src.rag_api:app --host 0.0.0.0 --port 8000
"""
from __future__ import annotations

import json
import logging
import os
import pickle
import re
import sys
import time
import urllib.request
from collections import defaultdict
from pathlib import Path
from typing import Any

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field
import chromadb

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src"))

from config import load_settings
from gemini_client import GeminiClient, GeminiError

logger = logging.getLogger("agrismart.rag_api")
logging.basicConfig(level=logging.INFO)

P3B_INDEXES = ROOT / "data" / "egypt_agricultural_knowledge" / "phase3b" / "indexes"
BGE_CHROMA_DIR = P3B_INDEXES / "bge_m3_dense"
BM25_PKL_PATH = P3B_INDEXES / "bge_m3_hybrid" / "bm25_index.pkl"
BGE_COLLECTION_NAME = "egypt_agri_bge_m3_dense_v1"
BGE_EMBED_MODEL = "bge-m3:latest"
RRF_K = 60.0
DENSE_WEIGHT = 0.70
BM25_WEIGHT = 0.30
# Calibrated from Phase 3B benchmark (answerable mean=0.685, unanswerable mean=0.495)
ABSTENTION_SIM_THRESHOLD = 0.51

RE_TOKENIZE = re.compile(r"[\u0621-\u064A]+|[A-Za-z0-9]+(?:[._-][A-Za-z0-9]+)*")
RE_INLINE_CITE = re.compile(r"\[([A-Z]+-[A-Z]+-\d+)(?:\s*[,،]\s*(?:p\.?|ص\.?)\s*(\d+))?\]")
RE_DANGLING_CITE = re.compile(r"\[[A-Z]+(?:-[A-Z0-9]*)*\s*$")
_LOCAL_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def verify_and_clean_citations(
    answer: str,
    sources: list[dict[str, Any]],
) -> tuple[str, dict[str, Any]]:
    """Verify every inline citation [DOC_ID, p. N] against the retrieved sources.

    - Resolves numeric chunk-index citations like [4, p. 27] or [3] to canonical
      [DOC_ID, p. N] ONLY when the index and page match the retrieved source.
    - Keeps citations whose (document_id, page) actually exist in retrieved sources.
    - Removes unsupported / invented document IDs, indices, or page numbers.
    - Strips any truncated trailing bracket fragment.
    """
    valid_pairs = {(s["document_id"], int(s["original_page_number"])) for s in sources}
    valid_docs = {s["document_id"] for s in sources}
    valid_cited: list[str] = []
    removed_cited: list[str] = []

    # Step 1: Normalize numeric index citations such as [4, p. 27] or [3]
    re_num_cite = re.compile(r"\[(\d+)(?:\s*[,،]\s*(?:p\.?|ص\.?)\s*(\d+))?\]")

    def _replace_numeric(match: re.Match) -> str:
        full = match.group(0)
        idx = int(match.group(1))
        page_str = match.group(2)
        if 1 <= idx <= len(sources):
            src = sources[idx - 1]
            src_doc = src["document_id"]
            src_page = int(src["original_page_number"])
            if page_str is None or int(page_str) == src_page:
                return f"[{src_doc}, p. {src_page}]"
        removed_cited.append(full)
        return ""

    normalized = re_num_cite.sub(_replace_numeric, answer or "")

    def _replace(match: re.Match) -> str:
        full = match.group(0)
        doc_id = match.group(1)
        page_str = match.group(2)
        if page_str is not None:
            pg = int(page_str)
            if (doc_id, pg) in valid_pairs:
                canon = f"[{doc_id}, p. {pg}]"
                valid_cited.append(canon)
                return canon
            removed_cited.append(full)
            return ""
        # Doc-only citation [DOC_ID] without page
        if doc_id in valid_docs:
            valid_cited.append(full)
            return full
        removed_cited.append(full)
        return ""

    cleaned = RE_INLINE_CITE.sub(_replace, normalized)
    cleaned = RE_DANGLING_CITE.sub("", cleaned)
    cleaned = re.sub(r"[ \t]{2,}", " ", cleaned).strip()
    audit = {
        "valid_citations": list(dict.fromkeys(valid_cited)),
        "removed_unsupported_citations": list(dict.fromkeys(removed_cited)),
        "all_citations_verified": len(removed_cited) == 0,
    }
    return cleaned, audit


def normalize_for_bm25(text: str) -> list[str]:
    t = text.replace("\u0640", "")
    t = re.sub(r"[إأآا]", "ا", t).replace("ى", "ي").replace("ة", "ه")
    return [tok.lower() for tok in RE_TOKENIZE.findall(t) if len(tok) >= 2]


class Phase3BHybridEngine:
    """Read-only Phase 3B BAAI/bge-m3 Dense + BM25 Hybrid (RRF k=60) + Gemini engine."""

    def __init__(self) -> None:
        self.settings = load_settings()
        self.ollama_embed_url = f"{self.settings.ollama_host.rstrip('/')}/api/embed"
        self.ollama_chat_url = f"{self.settings.ollama_host.rstrip('/')}/api/chat"

        # Load verified Phase 3B indexes strictly read-only
        self.chroma_client = chromadb.PersistentClient(path=str(BGE_CHROMA_DIR))
        self.collection = self.chroma_client.get_collection(BGE_COLLECTION_NAME)
        self.dense_count = self.collection.count()

        with open(BM25_PKL_PATH, "rb") as f:
            self.bm25 = pickle.load(f)
        self.bm25_vocab_size = len(self.bm25["idf"])

        # Reuse existing GeminiClient (API key stays strictly on backend)
        self.gemini: GeminiClient | None = None
        if self.settings.gemini_api_key:
            self.gemini = GeminiClient(
                api_key=self.settings.gemini_api_key,
                model=self.settings.gemini_model,
            )

    def _embed_bge_m3(self, text: str) -> list[float]:
        payload = json.dumps({
            "model": BGE_EMBED_MODEL,
            "input": [text],
            "truncate": True,
        }).encode("utf-8")
        req = urllib.request.Request(
            self.ollama_embed_url,
            data=payload,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with _LOCAL_OPENER.open(req, timeout=60) as resp:
            return json.loads(resp.read().decode("utf-8"))["embeddings"][0]

    def _bm25_search(self, query: str, top_n: int = 30) -> list[tuple[int, float]]:
        scores: dict[int, float] = defaultdict(float)
        idf = self.bm25["idf"]
        postings = self.bm25["postings"]
        doc_lens = self.bm25["doc_lens"]
        avgdl = self.bm25["avgdl"]
        k1 = self.bm25["k1"]
        b = self.bm25["b"]
        for tok in normalize_for_bm25(query):
            if tok not in postings:
                continue
            w = idf[tok]
            for idx, tf in postings[tok]:
                dl = doc_lens[idx]
                scores[idx] += w * (tf * (k1 + 1.0)) / (tf + k1 * (1.0 - b + b * dl / avgdl))
        return sorted(scores.items(), key=lambda x: -x[1])[:top_n]

    def retrieve(self, question: str, top_k: int = 5) -> tuple[list[dict[str, Any]], dict[str, Any]]:
        t0 = time.perf_counter()
        qvec = self._embed_bge_m3(question)
        dres = self.collection.query(
            query_embeddings=[qvec],
            n_results=30,
            include=["metadatas", "documents", "distances"],
        )
        bm_top = self._bm25_search(question, top_n=30)

        rrf: dict[str, float] = defaultdict(float)
        meta_lu: dict[str, dict[str, Any]] = {}
        doc_lu: dict[str, str] = {}
        sim_lu: dict[str, float] = {}

        for rk, (cid, m, doc, dist) in enumerate(
            zip(dres["ids"][0], dres["metadatas"][0], dres["documents"][0], dres["distances"][0]), 1
        ):
            rrf[cid] += DENSE_WEIGHT / (RRF_K + rk)
            meta_lu[cid] = m
            doc_lu[cid] = doc
            sim_lu[cid] = round(1.0 - float(dist), 4)

        for rk, (idx, _sc) in enumerate(bm_top, 1):
            cid = self.bm25["doc_ids"][idx]
            rrf[cid] += BM25_WEIGHT / (RRF_K + rk)
            meta_lu.setdefault(cid, self.bm25["doc_metas"][idx])

        fused = sorted(rrf.items(), key=lambda x: -x[1])[:top_k]

        # Fetch missing document text for any BM25-only hit
        missing_ids = [cid for cid, _ in fused if cid not in doc_lu]
        if missing_ids:
            fetched = self.collection.get(ids=missing_ids, include=["documents"])
            for cid, doc in zip(fetched["ids"], fetched["documents"]):
                doc_lu[cid] = doc

        sources = []
        for cid, rrf_sc in fused:
            m = meta_lu[cid]
            text_body = doc_lu.get(cid, "")
            sources.append({
                "chunk_id": cid,
                "document_id": m.get("document_id", ""),
                "title": m.get("title", ""),
                "organization": m.get("organization", ""),
                "original_page_number": int(m.get("original_page_number", 0)),
                "section_heading": m.get("section_heading") or None,
                "category": m.get("category", ""),
                "language": m.get("language", ""),
                "publication_year": None if int(m.get("publication_year", -1)) < 0 else int(m["publication_year"]),
                "egyptian_relevance": m.get("egyptian_relevance", ""),
                "source_url": m.get("source_url", ""),
                "currency_review_flag": bool(m.get("currency_review_flag", False)),
                "restrictions": m.get("restrictions") or "",
                "rrf_score": round(float(rrf_sc), 5),
                "dense_cosine_sim": sim_lu.get(cid),
                "snippet": re.sub(r"\s+", " ", text_body)[:320].strip(),
                "_full_text": text_body,
            })

        dense_sims = [s["dense_cosine_sim"] for s in sources if s["dense_cosine_sim"] is not None]
        max_sim = max(dense_sims) if dense_sims else 0.0
        diag = {
            "embedding_model": BGE_EMBED_MODEL,
            "dense_collection": BGE_COLLECTION_NAME,
            "dense_executed": True,
            "bm25_executed": True,
            "rrf_fusion_executed": True,
            "rrf_k": int(RRF_K),
            "top_k": top_k,
            "max_dense_cosine_sim": round(max_sim, 4),
            "retrieval_latency_ms": round((time.perf_counter() - t0) * 1000.0, 1),
        }
        return sources, diag

    def _build_prompt(self, question: str, sources: list[dict[str, Any]], history: list[dict[str, str]]) -> list[dict[str, str]]:
        is_english = not bool(re.search(r"[\u0600-\u06FF]", question))
        lang_rule = (
            "Respond in clear, professional English."
            if is_english
            else "أجب بلغة عربية واضحة ومبسطة ومناسبة للمزارع المصري (مع الحفاظ على المصطلحات العلمية والوحدات الدقيقة)."
        )
        system_prompt = (
            "You are AgriSmart AI (كوزة), an official Egyptian agricultural assistant grounded strictly in verified FAO and Egyptian Ministry of Agriculture publications.\n"
            f"{lang_rule}\n"
            "STRICT GROUNDING & CITATION RULES:\n"
            "1. Base every factual claim ONLY on the exact text of the retrieved sources below.\n"
            "2. Cite ONLY the exact [DOCUMENT_ID, p. PAGE] (for example [FAO-CROPS-018, p. 27], never bare numbers like [1] or [4, p. 27]) where that specific fact actually appears verbatim in the retrieved chunk. NEVER attach a citation to a fact that is not written in that specific chunk.\n"
            "3. Never invent document IDs, page numbers, pesticide dosages, or crop-specific symptoms not present in the retrieved chunks.\n"
            "4. Clearly distinguish retrieved source evidence from any brief general note; if a retrieved source is about another crop (e.g., potato or date palm), explicitly state which crop the source covers and do NOT claim it is tomato/wheat-specific.\n"
            "5. If a source is GENERAL_INTERNATIONAL or pre-2020 (currency_review_flag=True), note its year/scope briefly when relevant.\n"
            "6. If the retrieved context does NOT answer the user's question, explicitly state that the verified knowledge base does not contain sufficient evidence and do NOT cite any document IDs.\n"
        )

        ctx_blocks = []
        for i, s in enumerate(sources, 1):
            yr = s["publication_year"] if s["publication_year"] is not None else "unknown"
            ctx_blocks.append(
                f"[{i}] Document: {s['document_id']} | Title: {s['title']} | Org: {s['organization']} | "
                f"Page: {s['original_page_number']} | Year: {yr} | Relevance: {s['egyptian_relevance']} | "
                f"CurrencyFlag: {s['currency_review_flag']}\n"
                f"Content:\n{s['_full_text'][:1400]}"
            )
        context_str = "\n\n---\n\n".join(ctx_blocks)

        messages: list[dict[str, str]] = [{"role": "system", "content": system_prompt}]
        for h in history[-4:]:
            if h.get("role") in ("user", "assistant") and h.get("content"):
                messages.append({"role": h["role"], "content": h["content"][:800]})

        messages.append({
            "role": "user",
            "content": f"Retrieved Verified Sources:\n{context_str}\n\nUser Question:\n{question}",
        })
        return messages

    def _ollama_chat(self, messages: list[dict[str, str]]) -> str:
        payload = json.dumps({
            "model": self.settings.chat_model,
            "messages": messages,
            "stream": False,
            "options": {"temperature": 0.2, "num_predict": 512},
        }).encode("utf-8")
        req = urllib.request.Request(
            self.ollama_chat_url,
            data=payload,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with _LOCAL_OPENER.open(req, timeout=120) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            return data.get("message", {}).get("content", "").strip()

    def ask(self, question: str, history: list[dict[str, str]], top_k: int = 5) -> dict[str, Any]:
        t_total = time.perf_counter()
        sources, diag = self.retrieve(question, top_k=top_k)

        # Abstention check for clearly out-of-scope queries
        if diag["max_dense_cosine_sim"] < ABSTENTION_SIM_THRESHOLD:
            is_english = not bool(re.search(r"[\u0600-\u06FF]", question))
            abstain_msg = (
                "The verified Egyptian agricultural knowledge base does not contain sufficient official evidence to answer this question reliably. Please consult an agricultural extension specialist for topics outside the indexed official publications."
                if is_english
                else "لا تحتوي قاعدة المعرفة الزراعية المصرية الموثقة على أدلة رسمية كافية للإجابة على هذا السؤال بدقة. يُرجى الرجوع إلى أخصائي الإرشاد الزراعي المختص للاستفسارات خارج نطاق المطبوعات الرسمية المفهرسة."
            )
            return {
                "status": "ok",
                "supported": False,
                "answer": abstain_msg,
                "provider": "abstention_guard",
                "model": None,
                "retrieval": diag,
                "sources": [],
                "total_latency_ms": round((time.perf_counter() - t_total) * 1000.0, 1),
            }

        messages = self._build_prompt(question, sources, history)
        provider_used = "gemini"
        model_used = self.settings.gemini_model
        answer_text = ""

        if self.gemini is not None:
            try:
                sys_inst = messages[0]["content"]
                conv_parts = [f"{m['role'].upper()}: {m['content']}" for m in messages[1:]]
                answer_text = self.gemini.generate(
                    prompt="\n\n".join(conv_parts),
                    system_instruction=sys_inst,
                    temperature=0.2,
                    max_tokens=1200,
                )
            except GeminiError as e:
                logger.warning("Gemini failed (%s); falling back to local Ollama.", e)
                provider_used = "ollama_fallback"
                model_used = self.settings.chat_model
                answer_text = self._ollama_chat(messages)
        else:
            provider_used = "ollama"
            model_used = self.settings.chat_model
            answer_text = self._ollama_chat(messages)

        # Strip internal _full_text before returning to mobile client
        public_sources = [{k: v for k, v in s.items() if k != "_full_text"} for s in sources]

        # Deterministic citation verification against actual retrieved (doc_id, page) pairs
        answer_text, citation_audit = verify_and_clean_citations(answer_text, public_sources)

        # If the LLM explicitly abstained AND cited zero retrieved sources, do not attach irrelevant sources
        abstain_pat = re.compile(
            r"((?:does|do) not (?:contain|provide|include|have) (?:any |sufficient )?(?:information|evidence|data)|no (?:relevant )?(?:information|evidence|data)|cannot (?:provide|answer)|outside (?:the )?scope|unrelated to agriculture|لا تحتوي.*(?:معلومات|أدلة|بيانات)|لا توجد (?:معلومات|أدلة|بيانات) كافية)",
            re.I,
        )
        is_supported = not (
            bool(abstain_pat.search(answer_text))
            and len(citation_audit["valid_citations"]) == 0
        )
        if not is_supported:
            public_sources = []

        return {
            "status": "ok",
            "supported": is_supported,
            "answer": answer_text,
            "provider": provider_used,
            "model": model_used,
            "retrieval": diag,
            "citation_audit": citation_audit,
            "sources": public_sources,
            "total_latency_ms": round((time.perf_counter() - t_total) * 1000.0, 1),
        }


# --- FastAPI App ---
app = FastAPI(title="AgriSmart AI — Phase 3B Hybrid RAG API", version="1.0.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["GET", "POST", "OPTIONS"],
    allow_headers=["*"],
)

_engine: Phase3BHybridEngine | None = None


def get_engine() -> Phase3BHybridEngine:
    global _engine
    if _engine is None:
        _engine = Phase3BHybridEngine()
    return _engine


class HistoryTurn(BaseModel):
    role: str
    content: str


class AskRequest(BaseModel):
    question: str = Field(..., min_length=2, max_length=1500)
    history: list[HistoryTurn] = Field(default_factory=list)
    top_k: int = Field(default=5, ge=1, le=10)


@app.get("/health")
def health():
    eng = get_engine()
    return {
        "status": "ok",
        "retrieval_engine": "BAAI/bge-m3 Dense + Okapi BM25 Hybrid (RRF k=60)",
        "embedding_model": BGE_EMBED_MODEL,
        "dense_collection": BGE_COLLECTION_NAME,
        "dense_chunks": eng.dense_count,
        "bm25_vocab": eng.bm25_vocab_size,
        "rrf_k": int(RRF_K),
        "gemini_configured": eng.gemini is not None,
        "gemini_model": eng.settings.gemini_model,
        "ollama_fallback_model": eng.settings.chat_model,
    }


@app.post("/api/v1/rag/ask")
def ask_rag(req: AskRequest):
    q = req.question.strip()
    if not q:
        raise HTTPException(status_code=400, detail="Question cannot be empty.")
    try:
        eng = get_engine()
        hist = [{"role": h.role, "content": h.content} for h in req.history]
        return eng.ask(q, history=hist, top_k=req.top_k)
    except Exception as e:
        logger.exception("RAG API error")
        raise HTTPException(status_code=500, detail=f"RAG pipeline error: {type(e).__name__}: {e}")
