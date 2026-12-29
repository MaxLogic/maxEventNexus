@echo off
setlocal

if not exist build\analysis mkdir build\analysis

call :run weak build\analysis\benchmark-framework-smoke.csv
if errorlevel 1 exit /b %ERRORLEVEL%
call build\check-benchmark-smoke.bat build\analysis\benchmark-framework-smoke.csv framework-only
if errorlevel 1 exit /b %ERRORLEVEL%

call :run eventhorizon build\analysis\benchmark-eventhorizon-smoke.csv
if errorlevel 1 exit /b %ERRORLEVEL%
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'Stop';" ^
  "$rows = @(Import-Csv -LiteralPath 'build\analysis\benchmark-eventhorizon-smoke.csv');" ^
  "if ($rows.Count -ne 1 -or $rows[0].scenario -ne 'framework-compare' -or $rows[0].scheduler -ne 'EventHorizon' -or" ^
  "    $rows[0].delivery -ne 'async' -or $rows[0].consumers -ne '2' -or $rows[0].events -ne '2000' -or $rows[0].status -ne 'ok') {" ^
  "  throw 'Expected one successful async EventHorizon row for 2000 posts to two subscribers.'" ^
  "}" ^
  "Write-Host 'EventHorizon async smoke passed.'"
exit /b %ERRORLEVEL%

:run
set "lCsvPath=%~2"
if exist "%lCsvPath%" del /q "%lCsvPath%" >nul 2>&1
if exist "%lCsvPath%" exit /b 1

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'Stop';" ^
  "$lExe = Resolve-Path 'bench\SchedulerCompare.exe';" ^
  "$lArgs = @('--skip-schedulers','--framework=%~1','--events=2000','--consumers=2','--runs=1','--delivery=async','--max-inflight=0','--csv=%lCsvPath%');" ^
  "$lProc = [Diagnostics.Process]::Start([Diagnostics.ProcessStartInfo]@{FileName=$lExe.Path; Arguments=($lArgs -join ' '); UseShellExecute=$false});" ^
  "if (-not $lProc.WaitForExit(30000)) { $lProc.Kill(); $lProc.WaitForExit(); exit 124 }" ^
  "exit $lProc.ExitCode"
if errorlevel 1 exit /b %ERRORLEVEL%

if not exist "%lCsvPath%" (
  echo ERROR: framework benchmark smoke did not emit %lCsvPath%
  exit /b 1
)

exit /b 0
