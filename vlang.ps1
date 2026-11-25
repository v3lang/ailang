$ErrorActionPreference = 'Stop'
& python "$PSScriptRoot\vlang.py" @args
exit $LASTEXITCODE
