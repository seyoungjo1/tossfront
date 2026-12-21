@echo off
chcp 65001 >nul
rem Toss Front: pull the stock Sunmi payment-hardware service out of the full eMMC backup (read only).
rem Result: sunmi-pay.zip on the Desktop. Drag an emmc.img onto this file to use another backup.
set "PYTHONIOENCODING=utf-8"
set "HERE=%~dp0"
set "DESK="
for /f "usebackq delims=" %%D in (`powershell -NoProfile -Command "[Environment]::GetFolderPath([Environment+SpecialFolder]::Desktop)"`) do set "DESK=%%D"
if "%DESK%"=="" set "DESK=%USERPROFILE%\Desktop"
set "OUT=%DESK%\sunmi-pay.zip"
set "SRC=%~1"
if "%SRC%"=="" set "SRC=C:\tfdeck\ab326-backup\emmc.img"
if not exist "%SRC%" goto WSL
set "PY="
where py >nul 2>&1 && set "PY=py -3"
if "%PY%"=="" where python >nul 2>&1 && set "PY=python"
if "%PY%"=="" goto WSL
%PY% -I "%HERE%extract_sunmi.py" "%SRC%" "%OUT%"
goto DONE
:WSL
echo Windows backup copy not found - using the backup inside WSL (tossfront-ab326)...
wsl -d tossfront-ab326 -u root -- test -f /root/tossfront-ab326/plf-tools/debian/stock/emmc.img
if errorlevel 1 goto NOBACKUP
set "WSCRIPT=%HERE%extract_sunmi.py"
wsl -d tossfront-ab326 -u root -- bash -c "S=$(wslpath -a \"$1\"); D=$(wslpath -a \"$2\"); python3 -I \"$S\" /root/tossfront-ab326/plf-tools/debian/stock/emmc.img /tmp/sunmi-pay.zip && cp /tmp/sunmi-pay.zip \"$D/\"" _ "%WSCRIPT%" "%DESK%"
goto DONE
:NOBACKUP
echo.
echo No backup found. Expected C:\tfdeck\ab326-backup\emmc.img or the installer WSL backup.
echo Drag your emmc.img onto this file and try again.
:DONE
echo.
if exist "%OUT%" (echo Saved: %OUT%) else (echo Not saved - see the messages above.)
pause
