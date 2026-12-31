@echo off
setlocal
title Supplier Connect - phone connection
set "ADB=C:\Android\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=adb"
"%ADB%" start-server >nul 2>&1
echo Keep this window open while you use the app on your phone.
echo.
set "LAST="

:check
set "FOUND="
set "STATE=No phone found. Connect the cable, unlock the phone and turn on USB debugging."
for /f "skip=1 tokens=1,2" %%a in ('call "%ADB%" devices') do call :connect %%a %%b
if not defined FOUND goto report
netstat -ano | findstr /c:":5001 " | findstr LISTENING >nul || set "STATE=Phone connected, but the API is not running. Run: npm --prefix functions run start:functions"

:report
if not "%STATE%"=="%LAST%" echo %TIME:~0,8%  %STATE%
set "LAST=%STATE%"
ping -n 5 127.0.0.1 >nul
goto check

:connect
if "%~2"=="unauthorized" set "STATE=Tap Allow on the phone to allow USB debugging."
if not "%~2"=="device" goto :eof
"%ADB%" -s %~1 reverse tcp:5001 tcp:5001 >nul 2>&1
if errorlevel 1 goto :eof
set "FOUND=1"
set "STATE=Ready. The phone can reach the API."
goto :eof
