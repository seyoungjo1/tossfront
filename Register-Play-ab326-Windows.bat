@echo off
chcp 65001 >nul
rem Toss Front gen1 (PLF00WH) ab326: Play Protect uncertified-device registration (reads GSF ID over the USB diagnostic console)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ab326\windows.ps1" -Task gsf
