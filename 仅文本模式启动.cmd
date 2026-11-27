@echo off
cd /d "%~dp0"
rem The vision model is already on-demand in the WPF workbench. This compatibility
rem entry therefore opens the same signed-host UI without preloading vision.
start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0wpf-workbench\Launch-Workbench.ps1"
exit /b 0
