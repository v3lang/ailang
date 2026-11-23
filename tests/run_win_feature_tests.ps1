# 里程碑 4 Windows 功能回归：动态数组、结构体、文件 IO、C 式 for、多维下标、argv。
# stdout/stderr 分开捕获，再按“stderr 后接 stdout”的固定顺序比较，避免 PowerShell
# 合并管道时不保证原生输出顺序的问题。
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$root = Split-Path -Parent $scriptDir
$exe = Join-Path $root 'bin\v001.exe'
Set-Location $root

function Invoke-Exe([string]$exePath, [string]$src, [string[]]$extra) {
    $outFile = [IO.Path]::GetTempFileName()
    $errFile = [IO.Path]::GetTempFileName()
    try {
        # Native stderr must stay plain text; `2> file` turns it into
        # NativeCommandError records under Windows PowerShell 5.1.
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

function Check($name, [string[]]$extra) {
    $want = (Get-Content -Raw (Join-Path $root "tests\features\$name.out")) -replace "`r`n", "`n"
    $result = Invoke-Exe $exe "tests\features\$name.v" $extra
    if ($result.Rc -eq 0 -and $result.Text.TrimEnd("`n") -ceq $want.TrimEnd("`n")) {
        Write-Host "PASS  $name"
        return 0
    }
    Write-Host "FAIL  $name (rc=$($result.Rc))"
    $result.Text -split "`n" | ForEach-Object { Write-Host "      got: $_" }
    return 1
}

$fail = 0
$fail += Check 'array' @()
$fail += Check 'struct' @()
$fail += Check 'fileio' @()
$fail += Check 'for_c' @()
$fail += Check 'multi_index' @()
$fail += Check 'args' @('alpha', 'beta')
$fail += Check 'struct_types' @()
$fail += Check 'float_types' @()
$fail += Check 'zero_values' @()
$fail += Check 'struct_zero' @()
$fail += Check 'struct_array_zero' @()
Write-Host ""
if ($fail -eq 0) {
    Write-Host "11 passed, 0 failed (arrays / structs / scalar types / zero values / struct zero fields / struct array fields / floats / file IO / for / multi-index / argv)"
} else {
    Write-Host "$fail failed"
}
exit $fail
