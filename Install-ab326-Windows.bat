@echo off
chcp 65001 >nul
rem Toss Front gen1 (PLF00WH) ab326 -> Android 15 one-click launcher
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ab326\windows.ps1" %*
