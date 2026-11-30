@echo off
rem Stub helm for tests\installer\run.ps1. It logs each call to %INSTALLER_TEST_LOG%.
>>"%INSTALLER_TEST_LOG%" echo %~n0 %*
exit /b 0
