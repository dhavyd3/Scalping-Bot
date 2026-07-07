<#
.SYNOPSIS
    Bootstraps the dashboard virtualenv and launches Streamlit.

.DESCRIPTION
    Creates dashboard\.venv on first run (prefers Python 3.12/3.13 - the
    MetaTrader5 package has no 3.14 wheels yet), installs requirements,
    then runs the Streamlit app on http://localhost:8501.
#>
param(
    [int]$Port = 8501
)

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$dash = Join-Path $root "dashboard"
$venv = Join-Path $dash ".venv"
$python = Join-Path $venv "Scripts\python.exe"

if (-not (Test-Path $python)) {
    Write-Host "Creating virtual environment..." -ForegroundColor Cyan
    $created = $false
    foreach ($ver in @("3.12", "3.13")) {
        & py "-$ver" -m venv $venv 2>$null
        if ($LASTEXITCODE -eq 0 -and (Test-Path $python)) { $created = $true; break }
    }
    if (-not $created) {
        Write-Warning "Python 3.12/3.13 not found via 'py'; falling back to default 'python' (MetaTrader5 package may not install on 3.14+)."
        python -m venv $venv
    }
}

Write-Host "Installing requirements..." -ForegroundColor Cyan
& $python -m pip install --quiet --disable-pip-version-check -r (Join-Path $dash "requirements.txt")

if (-not (Test-Path (Join-Path $root ".env"))) {
    Write-Warning "No .env found at project root - copy .env.example to .env and fill in your account details."
}

Write-Host "Starting dashboard on http://localhost:$Port ..." -ForegroundColor Green
& $python -m streamlit run (Join-Path $dash "app.py") --server.port $Port
