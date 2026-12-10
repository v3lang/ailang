# Regression tests for the experimental TCC/C backend on Windows.
#
# Usage:
#   .\tests\run_tcc_tests.ps1
#   $env:TCC = 'C:\path\to\tcc.exe'; .\tests\run_tcc_tests.ps1

$ErrorActionPreference = 'Stop'
$Root = Resolve-Path (Join-Path $PSScriptRoot '..')
$CC = $env:TCC
if (-not $CC) {
    $Local = Join-Path $Root 'third\tcc\tcc.exe'
    if (Test-Path $Local) { $CC = $Local }
}
if (-not $CC -or -not (Test-Path $CC)) {
    throw 'tcc.exe not found; set TCC or place it at third\tcc\tcc.exe'
}

# stdout/stderr are captured separately: PowerShell does not preserve native
# write order in `2>&1 | Out-String`, so `eprint` becomes flaky.
function Invoke-Capture([string]$ExePath, [string[]]$ArgList) {
    $outFile = [IO.Path]::GetTempFileName()
    $errFile = [IO.Path]::GetTempFileName()
    try {
        $quoted = $ArgList | ForEach-Object { if ($_ -match ' ') { '"' + $_ + '"' } else { $_ } }
        $proc = Start-Process -FilePath $ExePath -ArgumentList $quoted `
            -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        $outText = [string](Get-Content -Raw -LiteralPath $outFile)
        $errText = [string](Get-Content -Raw -LiteralPath $errFile)
        return [pscustomobject]@{
            Text = (($errText + $outText) -replace "`r`n", "`n").TrimEnd("`n")
            Rc = $proc.ExitCode
        }
    } finally {
        Remove-Item -Force -ErrorAction SilentlyContinue $outFile, $errFile
    }
}

$Tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("vlang-tcc-tests-{0}" -f [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $Tmp | Out-Null

$Cases = @(
    'tests\language\basics\hello.v',
    'tests\language\basics\t1.v',
    'tests\language\basics\t2.v',
    'tests\language\basics\t3.v',
    'tests\language\basics\fib.v',
    'tests\language\basics\fizzbuzz.v',
    'tests\language\basics\strings.v',
    'tests\language\basics\loopctl.v',
    'tests\language\basics\decl.v',
    'tests\language\basics\core.v',
    'tests\language\basics\exit42.v',
    'tests\language\basics\eprint.v',
    'tests\features\array.v',
    'tests\features\struct_aot.v',
    'tests\features\struct_types.v',
    'tests\features\float_types.v',
    'tests\features\zero_values.v',
    'tests\features\struct_zero.v',
    'tests\features\struct_array_zero.v',
    'tests\features\fileio.v',
    'tests\features\for_c.v',
    'tests\features\multi_index.v'
)

$Pass = 0
$Fail = 0
foreach ($Rel in $Cases) {
    $Src = Join-Path $Root $Rel
    $Name = [System.IO.Path]::GetFileNameWithoutExtension($Rel)
    $CFile = Join-Path $Tmp "$Name.c"
    $Exe = Join-Path $Tmp "$Name.exe"

    & python (Join-Path $Root 'vlib\compiler\vtcc.py') $Src -o $CFile
    if ($LASTEXITCODE -ne 0) {
        Write-Host "FAIL(generate) $Rel"
        $Fail++
        continue
    }
    & $CC -std=c99 -w -O0 -o $Exe $CFile 2>$null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "FAIL(compile) $Rel"
        $Fail++
        continue
    }

    $Want = Invoke-Capture (Join-Path $Root 'bin\v001.exe') @($Src)
    $Got = Invoke-Capture $Exe @()
    if (($Want.Text -ceq $Got.Text) -and ($Want.Rc -eq $Got.Rc)) {
        $Pass++
    } else {
        Write-Host "FAIL(run) $Rel (interpreter rc=$($Want.Rc), C rc=$($Got.Rc))"
        Write-Host "      want: $($Want.Text)"
        Write-Host "      got:  $($Got.Text)"
        $Fail++
    }
}

# argv special case.
$Rel = 'tests\features\args.v'
$Src = Join-Path $Root $Rel
$CFile = Join-Path $Tmp 'args.c'
$Exe = Join-Path $Tmp 'args.exe'
& python (Join-Path $Root 'vlib\compiler\vtcc.py') $Src -o $CFile
& $CC -std=c99 -w -O0 -o $Exe $CFile
$Want = Invoke-Capture (Join-Path $Root 'bin\v001.exe') @($Src, 'alpha', 'beta')
# The C backend no longer prepends the source path to argv, so the compiled
# program sees exactly the argv the interpreter sees above.
$Got = Invoke-Capture $Exe @($Src, 'alpha', 'beta')
if (($Want.Text -ceq $Got.Text) -and ($Want.Rc -eq $Got.Rc)) {
    $Pass++
} else {
    Write-Host "FAIL(run) $Rel (interpreter rc=$($Want.Rc), C rc=$($Got.Rc))"
    $Fail++
}

Remove-Item -Recurse -Force $Tmp
Write-Host "$Pass passed, $Fail failed (compiler: $CC)"
if ($Fail -ne 0) { exit 1 }
