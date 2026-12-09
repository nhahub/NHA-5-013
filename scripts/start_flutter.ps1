<#
.SYNOPSIS
    Launches the Kooza Flutter application.
    Defaults to Chrome (port 8088); pass -Device android for emulator/physical phone.
#>
param(
    [string]$Device = "chrome",
    [int]$WebPort = 8088,
    [string]$RagApiBaseUrl = "http://127.0.0.1:8000",
    [string]$OpenWeatherApiKey = ""
)
$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
Set-Location "$RepoRoot\kouza_app\kouza_app"

$env:NO_PROXY = "127.0.0.1,localhost,::1"
$env:no_proxy = "127.0.0.1,localhost,::1"

$argsList = @("run", "-d", $Device, "--dart-define=RAG_API_BASE_URL=$RagApiBaseUrl")
if ($Device -eq "chrome" -or $Device -eq "edge") {
    $argsList += @("--web-port", "$WebPort")
}
if ($OpenWeatherApiKey -ne "") {
    $argsList += "--dart-define=OPENWEATHER_API_KEY=$OpenWeatherApiKey"
}

Write-Host "Launching Kooza Flutter app on '$Device' (RAG_API_BASE_URL=$RagApiBaseUrl)..." -ForegroundColor Green
& flutter @argsList
