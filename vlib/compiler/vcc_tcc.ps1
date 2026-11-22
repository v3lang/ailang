# Experimental TCC/C backend wrapper for vlang on Windows.
#
# Usage:
#   .\vlib\compiler\vcc_tcc.ps1 examples\hello.v [output.exe]
#
# TinyCC location:
#   set TCC=C:\path\to\tcc.exe
#   or place tcc.exe at third\tcc\tcc.exe
#   or add tcc.exe to PATH.

param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Src,
    [Parameter(Position = 1)]
    [string]$Out
)

$ErrorActionPreference = 'Stop'
$Root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$Python = if ($env:PYTHON) { $env:PYTHON } else { 'python' }

$Tcc = $env:TCC
if (-not $Tcc) {
    $LocalTcc = Join-Path $Root 'third\tcc\tcc.exe'
    if (Test-Path $LocalTcc) {
        $Tcc = $LocalTcc
    } else {
        $Cmd = Get-Command tcc.exe -ErrorAction SilentlyContinue
        if ($Cmd) { $Tcc = $Cmd.Source }
    }
}
if (-not $Tcc -or -not (Test-Path $Tcc)) {
    throw 'tcc.exe not found; set TCC, place it at third\tcc\tcc.exe, or add it to PATH'
}

if (-not $Out) {
    $Base = [System.IO.Path]::GetFileNameWithoutExtension($Src)
    $Out = Join-Path $Root "bin\$Base.exe"
    New-Item -ItemType Directory -Force -Path (Split-Path $Out) | Out-Null
}

$TmpC = Join-Path ([System.IO.Path]::GetTempPath()) ("vlang-tcc-{0}.c" -f [guid]::NewGuid().ToString('N'))
try {
    & $Python (Join-Path $Root 'vlib\compiler\vtcc.py') $Src -o $TmpC
    if ($LASTEXITCODE -ne 0) { throw 'vtcc.py failed' }
    & $Tcc -std=c99 -o $Out $TmpC
    if ($LASTEXITCODE -ne 0) { throw 'tcc failed' }
    Write-Host "built: $Out"
} finally {
    Remove-Item -Force -ErrorAction SilentlyContinue $TmpC
}
