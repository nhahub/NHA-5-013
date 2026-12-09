# KOOZA — AgriSmart AI 🌱

**Intelligent Egyptian Agricultural Decision-Support Platform (Flutter Application + Offline Random Forest ML + Hybrid RAG Assistant)**

**Kooza (AgriSmart AI)** combines an Arabic-first native **Flutter** application (`kouza_app`) with two verified AI subsystems designed for Egyptian farmers, extension engineers, and agronomy students:

1. **100% Offline Crop Recommendation (On-Device ML):** Pure-Dart 200-tree Random Forest inference (`0.80 MB` JSON asset, `99.55%` held-out benchmark accuracy across 22 crops, `0.0` max probability error across 1,500 Python-to-Dart parity tests).
2. **Ask Kooza — Egyptian Agricultural Hybrid RAG Assistant:** FastAPI backend (`src/rag_api.py`) serving **`BAAI/bge-m3` Dense (1,024-dim ChromaDB) + Okapi BM25 Hybrid fused via Weighted RRF (`k=60`)** over **12,374 validated chunks** from **97 official FAO & Egyptian MALR/DRC/APC publications**, powered by **Google Gemini (`gemini-3.5-flash-lite`)** with automatic local **Ollama (`llama3.2:3b`)** fallback and deterministic citation verification.

---

## Repository Contents & Preserved Assets

| Directory / File | Description |
|---|---|
| `kouza_app/kouza_app/` | Native Flutter application (5 active Arabic RTL tabs, offline Dart RF engine, `RagMarkdownText`, 23 passing widget/parity tests) |
| `src/` | FastAPI Hybrid RAG backend (`rag_api.py`, `config.py`, `gemini_client.py`) |
| `data/crop_recommendation.csv` | Original 2,200-row × 8-column balanced 22-crop ML dataset |
| `data/egypt_agricultural_knowledge/` | Official 100-document catalog CSV + Production Phase 3B ChromaDB (`bge_m3_dense`) & BM25 (`bge_m3_hybrid`) indexes (tracked via **Git LFS**) |
| `tests/` | Backend citation verification unit tests (`test_rag_citation_audit.py`) |
| `scripts/` | Windows PowerShell launch scripts (`start_backend.ps1`, `start_flutter.ps1`) |
| `Documentation/` | Project planning, literature review, requirements, SADD, and implementation PDFs |
| `docs/Kooza_Complete_Academic_Documentation/` | Complete 9-PDF academic documentation package |
| `Infographic/` | Arabic & English project visual infographics |

---

## System Architecture

![Kooza — AgriSmart AI Architecture](docs/images/architecture_overview.jpg)

```text
Flutter App (kouza_app)
 ├── Tab 1: Soil Analysis ──► Pure-Dart Random Forest Engine (200 trees, 0.80 MB JSON, 100% Offline)
 ├── Tab 2: Crop Library  ──► 22-Crop Arabic Encyclopedia (100% Offline)
 ├── Tab 3: Farming Tips  ──► Categorized Arabic Agronomic Tips (100% Offline)
 └── Tab 4: Ask Kooza     ──► HTTP POST /api/v1/rag/ask ──► FastAPI (src/rag_api.py :8000)
                                                              ├── Ollama bge-m3:latest (1024-dim) ──► ChromaDB (12,374 chunks, Top-30)
                                                              ├── Okapi BM25 (121,156 vocab, Top-30)
                                                              ├── Weighted RRF (0.70 Dense + 0.30 BM25, k=60) ──► Top-5 Chunks
                                                              ├── Abstention Guard (max_dense_cosine_sim < 0.51)
                                                              ├── Gemini 3.5 Flash Lite (Fallback: Ollama llama3.2:3b)
                                                              └── Deterministic Citation Verifier (verify_and_clean_citations)
```

---

## Prerequisites (Fresh Machine Setup)

1. **Git + Git LFS** (`git lfs install` — **required** to pull the pre-built ChromaDB and BM25 index files).
2. **Flutter SDK** (`3.24+`, verified on `3.50.1`) & Google Chrome (or Android SDK for mobile).
3. **Python 3.11 or 3.12** (64-bit).
4. **Ollama** (https://ollama.com/download) with required local models (~3.2 GB total):
   ```bash
   ollama pull bge-m3:latest
   ollama pull llama3.2:3b
   ```
5. **Google Gemini API Key** from https://aistudio.google.com/ *(recommended for primary Arabic/English generation; if omitted, the backend falls back automatically to Ollama `llama3.2:3b`)*.

---

## Installation & Configuration

```powershell
# 1. Clone repository with Git LFS
git lfs install
git clone https://github.com/nhahub/NHA-5-013.git
cd NHA-5-013

# 2. Create Python virtual environment & install backend dependencies
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install --upgrade pip
.\.venv\Scripts\python.exe -m pip install -r requirements.txt

# 3. Configure environment variables (NEVER commit .env)
copy .env.example .env
# Edit .env and set GEMINI_API_KEY=<your_key>

# 4. Install Flutter dependencies
cd kouza_app\kouza_app
flutter pub get
cd ..\..
```

| Environment Variable | Required? | Default | Description |
|---|---|---|---|
| `GEMINI_API_KEY` | Recommended | *(empty)* | Google Gemini API key (backend `.env` only — never in Flutter) |
| `GEMINI_MODEL` | No | `gemini-3.5-flash-lite` | Primary Gemini generation model |
| `OLLAMA_HOST` | Yes (for RAG) | `http://127.0.0.1:11434` | Local Ollama endpoint for `bge-m3:latest` embeddings & fallback LLM |
| `RAG_API_BASE_URL` | Flutter `--dart-define` | `http://127.0.0.1:8000` (Web) / `http://10.0.2.2:8000` (Android Emulator) | Backend API URL for `AskKoozaScreen` |
| `OPENWEATHER_API_KEY` | Optional `--dart-define` | *(empty)* | Enables GPS weather auto-fill in `SoilAnalysisScreen` (manual input works 100% offline) |

---

## How to Run

### Terminal 1 — Start FastAPI Hybrid RAG Backend (`http://127.0.0.1:8000`)
```powershell
.\scripts\start_backend.ps1
```
Verify backend health at `http://127.0.0.1:8000/health` (expected: `dense_chunks: 12374`, `bm25_vocab: 121156`, `rrf_k: 60`).

### Terminal 2 — Launch Kooza Flutter Application
```powershell
# Chrome Web (no Android Studio required)
.\scripts\start_flutter.ps1

# Android Emulator / Device
.\scripts\start_flutter.ps1 -Device android -RagApiBaseUrl "http://10.0.2.2:8000"
```

### Run Automated Tests
```powershell
# Backend citation audit tests
.\.venv\Scripts\python.exe -m pytest -v

# Flutter ML parity (1,500 cases), Markdown & RAG UI tests
cd kouza_app\kouza_app
flutter test --concurrency=1
```

---

## Live Application Preview

![Ask Kooza Live RAG Interface](docs/images/ask_kooza_live.png)

---

## Troubleshooting & Known Limitations

- **Localhost HTTP 400/403 behind VPN/Proxy:** Set `$env:NO_PROXY="127.0.0.1,localhost,::1"` (already included in `scripts/*.ps1`).
- **Missing ChromaDB/BM25 binary contents after clone:** Run `git lfs pull`.
- **ML Benchmark Scope:** `99.55%` held-out accuracy is on the 2,200-row Kaggle dataset; real-world Egyptian field validation is still needed.
- **RAG Knowledge Base:** 3 of 100 PDFs (`FAO-DISEASES-006`, `DRC-SOIL-001`, `FAO-IRRIGATION-007`) remain excluded pending Arabic OCR / decimal restoration; the 182 golden queries await human agronomist sign-off.
- **Chat Persistence & Deployment:** Ask Kooza history resets on app restart; FastAPI runs on local HTTP without authentication (add HTTPS + auth before public deployment).
