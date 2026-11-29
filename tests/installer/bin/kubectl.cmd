@echo off
rem Stub kubectl for tests\installer\run.ps1. It logs each call to %INSTALLER_TEST_LOG%.
rem The cluster serves no CRD and no Secret, so install.ps1 takes every create branch.
>>"%INSTALLER_TEST_LOG%" echo %~n0 %*
echo %* | findstr /C:"config current-context" >nul && (echo stub& exit /b 0)
echo %* | findstr /C:"get crd" /C:"get secret" >nul && exit /b 1
exit /b 0
