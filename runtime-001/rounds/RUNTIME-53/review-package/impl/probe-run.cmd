@echo off
setlocal
set WS=%1
set OUT=%2
cd /d "%WS%"
dsh headless --json --permission-mode %3 --approval-policy never - 1> "%OUT%" 2> "%OUT%.err" < "%WS%\p.txt"
echo EXITCODE=%errorlevel%>> "%OUT%"
endlocal
