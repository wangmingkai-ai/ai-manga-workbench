@echo off
setlocal
cd /d "%~dp0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0portable-launcher.ps1" -SelfTest
set "AIMANGA_SELFTEST_EXIT=%ERRORLEVEL%"
echo.
if "%AIMANGA_SELFTEST_EXIT%"=="0" (echo Self-test passed.) else (echo Self-test FAILED. See portable workflow status file.)
pause
exit /b %AIMANGA_SELFTEST_EXIT%
