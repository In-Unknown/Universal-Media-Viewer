@echo off
setlocal

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0portable_config\windows\repair-shell.ps1" -Interactive
if errorlevel 1 pause
endlocal
