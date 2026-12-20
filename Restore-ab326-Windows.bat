@echo off
chcp 65001 >nul
rem Toss Front gen1 (PLF00WH) ab326: restore the original backup
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ab326\windows.ps1" -Task restore
