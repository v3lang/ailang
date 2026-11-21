# Regression tests for bin\v001.exe (the Windows build), compared with the
# same golden files the Linux suite uses. PowerShell joins native stdout with
# CRLF, so both sides are normalised to LF before comparison.
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root 'bin\v001.exe'
if (-not (Test-Path $exe)) { Write-Host "missing $exe -- run build_win.sh"; exit 1 }
$pass = 0
$fail = 0
Get-ChildItem (Join-Path $root 'tests\cases\*.v') | ForEach-Object {
    $name = $_.BaseName
    $want = (Get-Content -Raw (Join-Path $root "tests\expected\$name.out")) -replace "`r`n", "`n"
    $wantRc = 0
    $rcFile = Join-Path $root "tests\expected\$name.rc"
    if (Test-Path $rcFile) { $wantRc = [int](Get-Content -Raw $rcFile) }

    $got = (& $exe $_.FullName 2>&1 | Out-String) -replace "`r`n", "`n"
    $gotRc = $LASTEXITCODE

    if ($got.TrimEnd("`n") -ceq $want.TrimEnd("`n") -and $gotRc -eq $wantRc) {
        Write-Host ("PASS  {0,-10} rc={1}" -f $name, $gotRc)
        $pass++
    } else {
        Write-Host ("FAIL  {0} (want rc={1}, got rc={2})" -f $name, $wantRc, $gotRc)
        $got -split "`n" | ForEach-Object { Write-Host "      got: $_" }
        $fail++
    }
}
Write-Host ""
Write-Host "$pass passed, $fail failed"
if ($fail -ne 0) { exit 1 }
