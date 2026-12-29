@echo off
setlocal
if "%~1"=="" (
  echo Usage: %~nx0 ^<analysis-summary-md^> [threshold-csv]
  exit /b 2
)
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0check-analysis-thresholds.ps1" %*
exit /b %ERRORLEVEL%
