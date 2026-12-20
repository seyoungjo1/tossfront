@echo off
rem Upload CustomEventList.json (same folder) to Firebase for the Toss Front calendar.
rem Put this file next to CustomEventList.json and set it as dswcal "after bat".
rem First run: double-click to enter the Firebase address and password.
rem /q = no pause at the end (dswcal passes /q).
setlocal
set "HERE=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%HERE%upload-calendar.ps1" %*
set "RC=%ERRORLEVEL%"
if /i not "%~1"=="/q" pause
exit /b %RC%
