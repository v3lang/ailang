<#
.SYNOPSIS
    用仓库内的 C 种子构建自举编译器，不经过 Python。

.EXAMPLE
    pwsh -NoProfile -File build_selfhost.ps1

.EXAMPLE
    pwsh -NoProfile -File build_selfhost.ps1 -Cc third\tcc\tcc.exe

.EXAMPLE
    pwsh -NoProfile -File build_selfhost.ps1 -Check

.EXAMPLE
    pwsh -NoProfile -File build_selfhost.ps1 -Release
    发布构建：默认改用 gcc 并以 -O2 编种子与编译器自身（产物约 3.5 MB，
    比 tcc 版小一半多、编译速度快约 1.5 倍，代价是几分钟的 C 优化时间）。
#>
[CmdletBinding()]
param(
    [string]$Cc = '',
    [switch]$Check,
    [switch]$Release
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
Set-Location $root

$seed = Join-Path $root 'bootstrap\stage1.c'
$src = Join-Path $root 'selfhost\codegen.v'
$crt = Join-Path $root 'vlib\compiler\crt'
$stage1 = Join-Path $root 'bin\vlang-stage1.exe'
$final = Join-Path $root 'bin\vlang.exe'
$oomHint = 'note: compiling selfhost/codegen.v peaks near 4 GB in a 64-bit build; a 4 GB box gets OOM-killed (known limitation, see roadmap.md)'

if (-not (Test-Path -LiteralPath $seed)) { Write-Error "missing seed: $seed"; exit 2 }
if (-not (Test-Path -LiteralPath (Join-Path $crt 'funcs.c'))) { Write-Error "missing runtime: $crt\funcs.c"; exit 2 }
New-Item -ItemType Directory -Force (Join-Path $root 'bin') | Out-Null

function Find-Cc {
    param([string]$Explicit, [switch]$PreferGcc)
    if ($Explicit) {
        if (-not (Test-Path -LiteralPath $Explicit)) { Write-Error "C compiler not found: $Explicit"; exit 2 }
        return (Resolve-Path -LiteralPath $Explicit).Path
    }
    $tcc = Join-Path $root 'third\tcc\tcc.exe'
    $gcc = Join-Path $root 'third\pygcc\py_win_x86_64_gcc\data_pack\w64devkit\bin\gcc.exe'
    # -Release 要的是优化产物：有 gcc 就先用 gcc，tcc 排在后面当退路。
    $candidates = if ($PreferGcc) { @($gcc, $tcc) } else { @($tcc, $gcc) }
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    $names = if ($PreferGcc) { @('gcc', 'cc', 'tcc') } else { @('gcc', 'tcc', 'cc') }
    foreach ($name in $names) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    Write-Error 'no C compiler found; pass -Cc <path> or run scripts\setup_tools.py'
    exit 2
}

$cc = Find-Cc -Explicit $Cc -PreferGcc:$Release
$seedOpt = if ($Release) { '-O2' } else { '-O1' }
$selfOpt = @()
if ($Release) { $selfOpt = @('--cc-opt', '-O2') }
# w64devkit 的 gcc 需要同目录的 as 以及 System32 在 PATH 上；这里一次性补齐。
$env:PATH = "$(Split-Path -Parent $cc);$env:PATH"
if ($env:PATH -notlike '*C:\Windows\System32*') {
    $env:PATH = "C:\Windows\System32;C:\Windows;$env:PATH"
}

function Invoke-Step {
    param([string]$Label, [scriptblock]$Body)
    Write-Host "== $Label =="
    & $Body
    if ($LASTEXITCODE -ne 0) { Write-Error "$Label failed (exit $LASTEXITCODE)"; exit $LASTEXITCODE }
}

function Test-SameFile {
    param([string]$Left, [string]$Right)
    $a = (Get-FileHash -LiteralPath $Left -Algorithm SHA256).Hash
    $b = (Get-FileHash -LiteralPath $Right -Algorithm SHA256).Hash
    if ($a -ne $b) {
        Write-Host "mismatch: seed=$b regenerated=$a" -ForegroundColor Red
        return $false
    }
    Write-Host "seed OK: $($b.Substring(0, 12)) · $((Get-Item -LiteralPath $Right).Length) bytes"
    return $true
}

# 种子拷到**全新**的子目录再编：生成的 C 里是 `#include "funcs.c"`，C 预处理器
# 先找“包含者所在目录”，再找 `-I`。上一次构建用 `-c` 留在同一目录根下的 funcs.c
# 会把运行时的正确副本顶掉，症状是种子编译时报 `undefined symbol: v_ffi_*`。
# 目录建在仓库里（.build\，已 gitignore），不往 %TEMP% 写任何东西——系统临时目录
# 上层的 v.mod 还曾把测试夹具变成“多文件 main 工程”（见 CHANGELOG 的 S7 条目）。
$tmpDir = Join-Path $root ".build\selfhost-$PID"
New-Item -ItemType Directory -Force $tmpDir | Out-Null
$seedCopy = Join-Path $tmpDir 'seed.c'
$seedCheck = Join-Path $tmpDir 'seed-check.c'
$stage2Check = Join-Path $tmpDir 'stage2-check.c'

try {
    Copy-Item -LiteralPath $seed -Destination $seedCopy -Force

    Invoke-Step "seed -> bin\vlang-stage1.exe ($cc $seedOpt)" {
        & $cc $seedOpt -o $stage1 $seedCopy -I $crt -lws2_32
    }

    Invoke-Step 'stage1 regenerates its own C; it must equal the seed' {
        & $stage1 -c $src -o $seedCheck
        if ($LASTEXITCODE -ne 0) { Write-Host $oomHint; exit 1 }
        if (-not (Test-SameFile -Left $seedCheck -Right $seed)) { exit 1 }
        $global:LASTEXITCODE = 0
    }

    if (-not $Check) {
        Invoke-Step 'stage1 compiles itself -> bin\vlang.exe' {
            & $stage1 $src -o $final --cc $cc --no-cache @selfOpt
            if ($LASTEXITCODE -ne 0) { Write-Host $oomHint; exit 1 }
            $global:LASTEXITCODE = 0
        }
        Invoke-Step 'bin\vlang.exe regenerates the same C (fixed point)' {
            & $final -c $src -o $stage2Check
            if ($LASTEXITCODE -ne 0) { Write-Host $oomHint; exit 1 }
            if (-not (Test-SameFile -Left $stage2Check -Right $seed)) { exit 1 }
            $global:LASTEXITCODE = 0
        }
        Invoke-Step 'smoke: bin\vlang.exe builds hello' {
            & $final examples\basics\hello.v -o (Join-Path $root 'bin\hello-bootstrap.exe') --no-cache
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
            & (Join-Path $root 'bin\hello-bootstrap.exe')
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
            $global:LASTEXITCODE = 0
        }
        $size = (Get-Item -LiteralPath $final).Length
        $mode = if ($Release) { "release ($seedOpt)" } else { 'debug (tcc/-O1)' }
        Write-Host "OK: bin\vlang.exe built from the C seed without Python" -ForegroundColor Green
        Write-Host "    mode: $mode · $size bytes"
    }
    else {
        Write-Host 'seed OK: matches the C produced by its own compiler'
    }
}
finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
