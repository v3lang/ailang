# 里程碑 4 Windows 功能回归：动态数组、结构体、文件 IO、argv。
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root 'bin\v001.exe'
Set-Location $root
function Check($name, [string[]]$extra) {
    $want = (Get-Content -Raw (Join-Path $root "tests\features\$name.out")) -replace "`r`n", "`n"
    if ($extra) {
        $got = (& $exe "tests\features\$name.v" @extra 2>&1 | Out-String) -replace "`r`n", "`n"
    } else {
        $got = (& $exe "tests\features\$name.v" 2>&1 | Out-String) -replace "`r`n", "`n"
    }
    $rc = $LASTEXITCODE
    if ($rc -eq 0 -and $got.TrimEnd("`n") -ceq $want.TrimEnd("`n")) {
        Write-Host "PASS  $name"
        return 0
    }
    Write-Host "FAIL  $name (rc=$rc)"
    $got -split "`n" | ForEach-Object { Write-Host "      got: $_" }
    return 1
}
$fail = 0
$fail += Check 'array' @()
$fail += Check 'struct' @()
$fail += Check 'fileio' @()
$fail += Check 'args' @('alpha', 'beta')
Write-Host ""
if ($fail -eq 0) {
    Write-Host "4 passed, 0 failed (arrays / structs / file IO / argv)"
} else {
    Write-Host "$fail failed"
}
exit $fail
