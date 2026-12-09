<#
.SYNOPSIS
    Starts the Kooza FastAPI Hybrid RAG Backend (BAAI/bge-m3 + BM25 RRF k=60 + Gemini) on port 8000.
#>
param(
    [int]$Port = 8000,
    [string]$BindHost = "0.0.0.0"
)
$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $RepoRoot

$env:NO_PROXY = "127.0.0.1,localhost,::1"
$env:no_proxy = "127.0.0.1,localhost,::1"

$PythonExe = if (Test-Path "$RepoRoot\.venv\Scripts\python.exe") {
    "$RepoRoot\.venv\Scripts\python.exe"
} else {
    "python"
}

Write-Host "Starting Kooza FastAPI RAG Backend on http://127.0.0.1:$Port ..." -ForegroundColor Green
& $PythonExe -m uvicorn src.rag_api:app --host $BindHost --port $Port
