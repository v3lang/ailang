@echo off
setlocal
if defined PYTHON (set "PY=%PYTHON%") else (set "PY=python")
"%PY%" "%~dp0vlib\compiler\vcc.py" %*
exit /b %ERRORLEVEL%
