@echo off
setlocal
set ROOT=F:\DSH\test_demo\draft\gh-sync\runtime-001\rounds\RUNTIME-53
set STAMP=20261205T075325Z
set LOG=%ROOT%\evidence\%STAMP%\05_reports\task02-run.log
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%ROOT%\impl\r53-main.ps1" -RoundRoot "%ROOT%" -RunStamp "%STAMP%" -Mode inject -TaskId TASK-02 1> "%LOG%" 2>&1
echo EXITCODE=%errorlevel% >> "%LOG%"
endlocal

