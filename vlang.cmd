@echo off
setlocal
if defined PYTHON (set "PY=%PYTHON%") else (set "PY=python")
"%PY%" "%~dp0vlang.py" %*
exit /b %ERRORLEVEL%
