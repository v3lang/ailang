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
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Src,
    [Parameter(Position = 1)]
    [string]$Out,
    [switch]$Release,
    [ValidateSet('auto', 'tcc', 'gcc', 'clang')]
    [string]$Cc = 'auto',
    [switch]$Asm,
    [switch]$KeepC,
    [switch]$ShowCommands
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$Python = if ($env:PYTHON) { $env:PYTHON } else { 'python' }

$CliArgs = @($Src)
if ($Out) { $CliArgs += @('-o', $Out) }
if ($Release) { $CliArgs += '--release' }
if ($Cc -ne 'auto') { $CliArgs += @('--cc', $Cc) }
if ($Asm) { $CliArgs += '--asm' }
if ($KeepC) { $CliArgs += '--keep-c' }
if ($ShowCommands) { $CliArgs += '--verbose' }

& $Python (Join-Path $Root 'vlib\compiler\vcc.py') @CliArgs
exit $LASTEXITCODE
