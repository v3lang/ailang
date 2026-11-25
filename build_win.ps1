# Build the Windows interpreter (PE) on Windows itself.
#
# GNU as/ld shipped in w64devkit are used directly: assemble every freestanding
# module with `as --64`, link with `ld -m i386pep`, then inject KERNEL32 imports
# with vlib/compiler/pewrap.py.  The assembler rejects `.note.GNU-stack` in
# non-ELF output, so that directive is filtered into temporary copies.
#
# Usage:
#   pwsh -NoProfile -ExecutionPolicy Bypass -File build_win.ps1
#   pwsh -NoProfile -ExecutionPolicy Bypass -File build_win.ps1 -NoSmoke
#   pwsh -NoProfile -ExecutionPolicy Bypass -File build_win.ps1 -Out bin\v001.exe

param(
    [string]$Out = "",
    [string]$As = "",
    [string]$Ld = "",
    [switch]$NoSmoke,
    [switch]$KeepRaw
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Push-Location $root
try {
    $modules = @(
        "data", "rt", "rt_win", "lexer", "parser",
        "structs", "astdump", "eval", "main", "start_win"
    )
    $objDir = Join-Path $root "bin\obj"
    New-Item -ItemType Directory -Force -Path $objDir | Out-Null

    $w64 = Join-Path $root "third\pygcc\py_win_x86_64_gcc\data_pack\w64devkit\bin"
    if (-not $As) { $As = Join-Path $w64 "as.exe" }
    if (-not $Ld) { $Ld = Join-Path $w64 "ld.exe" }
    if (-not (Test-Path -LiteralPath $As)) {
        throw "assembler not found: $As (run scripts\setup_tools.py)"
    }
    if (-not (Test-Path -LiteralPath $Ld)) {
        throw "linker not found: $Ld (run scripts\setup_tools.py)"
    }
    $python = (Get-Command python -ErrorAction Stop).Source
    $pewrap = Join-Path $root "vlib\compiler\pewrap.py"
    if (-not $Out) { $Out = Join-Path $root "bin\v001.exe" }
    $Out = [IO.Path]::GetFullPath($Out)
    $raw = Join-Path $objDir "v001.raw.exe"

    $objects = @()
    foreach ($m in $modules) {
        $src = Join-Path $root "vlib\compiler\$m.s"
        $clean = Join-Path $objDir "w_$m.s"
        $obj = Join-Path $objDir "w_$m.o"
        $lines = [IO.File]::ReadAllLines($src)
        $lines = $lines | Where-Object {
            $_ -notmatch '^\s*\.section\s+\.note\.GNU-stack'
        }
        [IO.File]::WriteAllLines($clean,
            [string[]]$lines, [Text.UTF8Encoding]::new($false))
        & $As --64 -I vlib/compiler -o $obj $clean
        if ($LASTEXITCODE -ne 0) { throw "as failed: $m" }
        $objects += $obj
    }

    & $Ld -m i386pep -e _start --subsystem console --stack 8388608 `
        -o $raw @objects
    if ($LASTEXITCODE -ne 0) { throw "ld failed" }
    & $python $pewrap $raw $Out
    if ($LASTEXITCODE -ne 0) { throw "pewrap failed" }

    if (-not $KeepRaw) { Remove-Item -LiteralPath $raw -Force -ErrorAction SilentlyContinue }
    Write-Output "built $Out"

    if (-not $NoSmoke) {
        $hello = Join-Path $root "examples\basics\hello.v"
        $text = & $Out $hello
        if ($LASTEXITCODE -ne 0) { throw "smoke test failed" }
        if ($text.Trim() -ne "hello, world") {
            throw "smoke test produced unexpected output: $text"
        }
        Write-Output "smoke: hello, world"
    }
}
finally {
    Pop-Location
}
