# Regression tests for bin\v001.exe (the Windows build), compared with the
# same golden files the Linux suite uses. stdout and stderr are captured to
# separate files: PowerShell's 2>&1 merge does not preserve native write order,
# so stderr is prepended explicitly (diagnostics are emitted before normal
# output in the eprint case) and both sides are normalised to LF.
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$root = Split-Path -Parent $scriptDir
$exe = Join-Path $root 'bin\v001.exe'
if (-not (Test-Path $exe)) { Write-Host "missing $exe -- run build_win.ps1 (Windows) or build_win.sh (POSIX)"; exit 1 }

function Invoke-Exe([string]$exePath, [string]$src, [string[]]$extra) {
    $outFile = [IO.Path]::GetTempFileName()
    $errFile = [IO.Path]::GetTempFileName()
    try {
        # Start-Process keeps native stderr as plain text. In Windows PowerShell
        # 5.1, `2> file` wraps each stderr line in a NativeCommandError record,
        # so the golden comparison would fail even when the compiler is correct.
        $argList = @($src) + $extra
        $quoted = $argList | ForEach-Object { if ($_ -match ' ') { '"' + $_ + '"' } else { $_ } }
        $proc = Start-Process -FilePath $exePath -ArgumentList $quoted `
            -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        $rc = $proc.ExitCode
        $outText = [string](Get-Content -Raw -LiteralPath $outFile)
        $errText = [string](Get-Content -Raw -LiteralPath $errFile)
        return [pscustomobject]@{
            Text = (($errText + $outText) -replace "`r`n", "`n")
            Rc = $rc
        }
    } finally {
        Remove-Item -Force -ErrorAction SilentlyContinue $outFile, $errFile
    }
}

$pass = 0
$fail = 0
Get-ChildItem (Join-Path $root 'tests\language\*\*.v') | ForEach-Object {
    $name = $_.BaseName
    $want = (Get-Content -Raw ([IO.Path]::ChangeExtension($_.FullName, '.out'))) -replace "`r`n", "`n"
    $wantRc = 0
    $rcFile = [IO.Path]::ChangeExtension($_.FullName, '.rc')
    if (Test-Path $rcFile) { $wantRc = [int](Get-Content -Raw $rcFile) }

    $result = Invoke-Exe $exe $_.FullName @()

    if ($result.Text.TrimEnd("`n") -ceq $want.TrimEnd("`n") -and $result.Rc -eq $wantRc) {
        Write-Host ("PASS  {0,-10} rc={1}" -f $name, $result.Rc)
        $pass++
    } else {
        Write-Host ("FAIL  {0} (want rc={1}, got rc={2})" -f $name, $wantRc, $result.Rc)
        $result.Text -split "`n" | ForEach-Object { Write-Host "      got: $_" }
        $fail++
    }
}
Write-Host ""
Write-Host "$pass passed, $fail failed"
if ($fail -ne 0) { exit 1 }
