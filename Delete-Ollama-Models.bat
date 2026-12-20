@echo off
chcp 65001 >nul
rem Ollama model cleaner: opens a local web page to search and delete Ollama models
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\ollama-cleaner\cleaner.ps1"
pause
