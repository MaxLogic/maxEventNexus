@echo off
setlocal

pushd "%~dp0"

call build-tests.bat
set "EXITCODE=%ERRORLEVEL%"
if not "%EXITCODE%"=="0" (
  popd
  exit /b %EXITCODE%
)
call tests\MaxEventNexusTests.exe --stress-suite
set "EXITCODE=%ERRORLEVEL%"

popd
exit /b %EXITCODE%
