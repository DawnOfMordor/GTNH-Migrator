@echo off
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
rem Start.cmd uses the same PowerShell GUI without the compiled launcher.
start "" "%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0src\GtnhMigrator.Gui.ps1"
endlocal
