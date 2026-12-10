# vlang default compiler driver: TCC / C99 by default.
#
# PowerShell-native usage:
#   .\vcc.ps1 examples\basics\hello.v
#   .\vcc.ps1 examples\basics\fib.v -Out bin\fib.exe -Release
#   .\vcc.ps1 examples\basics\hello.v -Asm -Out bin\hello-asm.exe
#
# For GNU-style flags (-o, --release) use .\vcc.cmd or call vcc.py directly.
# On Windows the legacy -Asm backend is unavailable; use the C backend or WSL.

param(
    [Parameter(Position = 0)]
    [string]$Src,
    [Parameter(Position = 1)]
    [string]$Out,
    [switch]$Release,
    [ValidateSet('auto', 'tcc', 'gcc', 'clang')]
    [string]$Cc = 'auto',
    [switch]$Asm,
    [switch]$KeepC,
    [switch]$ShowCommands,
    [switch]$NoCache,
    [switch]$Version
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$Python = if ($env:PYTHON) { $env:PYTHON } else { 'python' }

if ($Version) {
    & $Python (Join-Path $Root 'vlib\compiler\vcc.py') '-v'
    exit $LASTEXITCODE
}

if (-not $Src) {
    Write-Error 'missing source file: .\vcc.ps1 <file.v> [-Out <exe>] [-Release] [-Cc tcc|gcc|clang] [-NoCache] [-Version]'
    exit 2
}

$CliArgs = @($Src)
if ($Out) { $CliArgs += @('-o', $Out) }
if ($Release) { $CliArgs += '--release' }
if ($Cc -ne 'auto') { $CliArgs += @('--cc', $Cc) }
if ($Asm) { $CliArgs += '--asm' }
if ($KeepC) { $CliArgs += '--keep-c' }
if ($ShowCommands) { $CliArgs += '--verbose' }
if ($NoCache) { $CliArgs += '--no-cache' }

& $Python (Join-Path $Root 'vlib\compiler\vcc.py') @CliArgs
exit $LASTEXITCODE
