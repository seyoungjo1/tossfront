@echo off
chcp 65001 >nul
rem Toss Front all-in-one OS installer launcher (Windows)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0installer\tossfront.ps1" %*
if errorlevel 1 pause
