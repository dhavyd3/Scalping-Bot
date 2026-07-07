<#
.SYNOPSIS
    Installs the TrailingStopReverse EA into MetaTrader 5 data folders.

.DESCRIPTION
    Copies mql5\Experts\TrailingStopReverse.mq5 and the
    mql5\Include\TrailingStopReverse\ include folder into every detected MT5
    data folder (%APPDATA%\MetaQuotes\Terminal\<id>\MQL5), or into -DataDir
    when given. With -Compile it also tries to compile via MetaEditor
    (located through each terminal's origin.txt).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\install_ea.ps1
    powershell -ExecutionPolicy Bypass -File scripts\install_ea.ps1 -Compile
    powershell -ExecutionPolicy Bypass -File scripts\install_ea.ps1 -DataDir "C:\...\Terminal\ABC123"
#>
param(
    [string]$DataDir = "",
    [switch]$Compile
)

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$srcExpert = Join-Path $root "mql5\Experts\TrailingStopReverse.mq5"
$srcInclude = Join-Path $root "mql5\Include\TrailingStopReverse"

if (-not (Test-Path $srcExpert)) { throw "Cannot find $srcExpert" }
if (-not (Test-Path $srcInclude)) { throw "Cannot find $srcInclude" }

# --- discover MT5 data folders -------------------------------------------
$targets = @()
if ($DataDir) {
    $targets = @($DataDir)
} else {
    $terminalRoot = Join-Path $env:APPDATA "MetaQuotes\Terminal"
    if (Test-Path $terminalRoot) {
        $targets = Get-ChildItem $terminalRoot -Directory |
            Where-Object { Test-Path (Join-Path $_.FullName "MQL5") } |
            Select-Object -ExpandProperty FullName
    }
}
if (-not $targets) {
    throw "No MT5 data folder found. Open MT5 once, or pass -DataDir <path to ...\MetaQuotes\Terminal\<id>>."
}

foreach ($t in $targets) {
    $expertsDir = Join-Path $t "MQL5\Experts"
    $includeDir = Join-Path $t "MQL5\Include\TrailingStopReverse"
    New-Item -ItemType Directory -Force $includeDir | Out-Null
    Copy-Item $srcExpert -Destination $expertsDir -Force
    Copy-Item (Join-Path $srcInclude "*") -Destination $includeDir -Force
    Write-Host "Installed EA into: $t" -ForegroundColor Green

    if ($Compile) {
        $originFile = Join-Path $t "origin.txt"
        $metaeditor = $null
        if (Test-Path $originFile) {
            $installDir = (Get-Content $originFile -TotalCount 1).Trim()
            $candidate = Join-Path $installDir "metaeditor64.exe"
            if (Test-Path $candidate) { $metaeditor = $candidate }
        }
        if (-not $metaeditor) {
            Write-Warning "MetaEditor not found for $t - compile manually in MetaEditor (F7)."
            continue
        }
        $mq5 = Join-Path $expertsDir "TrailingStopReverse.mq5"
        $log = Join-Path $env:TEMP "tsr_compile.log"
        & $metaeditor /compile:"$mq5" /inc:"$(Join-Path $t 'MQL5')" /log:"$log" | Out-Null
        if (Test-Path $log) {
            $result = Get-Content $log | Select-Object -Last 5
            Write-Host ($result -join "`n")
        }
        $ex5 = [System.IO.Path]::ChangeExtension($mq5, ".ex5")
        if (Test-Path $ex5) {
            Write-Host "Compiled OK: $ex5" -ForegroundColor Green
        } else {
            Write-Warning "Compilation did not produce an .ex5 - check the log above / compile in MetaEditor."
        }
    }
}

Write-Host "`nDone. In MT5: refresh the Navigator (right-click Expert Advisors > Refresh)," -ForegroundColor Cyan
Write-Host "then drag TrailingStopReverse onto a XAUUSDm chart and enable Algo Trading." -ForegroundColor Cyan
