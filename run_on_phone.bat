@echo off
setlocal
title Supplier Connect - run on phone
cd /d "%~dp0"

rem ---- Find adb ----
set "ADB=C:\Android\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=adb"

rem ---- Find the phone ----
set "PHONE="
set "WAITING="
"%ADB%" start-server >nul 2>&1
for /f "skip=1 tokens=1,2" %%a in ('call "%ADB%" devices') do call :check_device %%a %%b
if defined PHONE goto start_api
if defined WAITING goto not_allowed
goto no_phone

:start_api
echo Phone found: %PHONE%
netstat -ano | findstr /c:":5001 " | findstr LISTENING >nul && goto api_ready
echo Starting the local API in a new window. Keep that window open.
start "Supplier Connect API" cmd /k npm --prefix functions run start:functions
set /a TRIES=0

:wait_api
netstat -ano | findstr /c:":5001 " | findstr LISTENING >nul && goto api_ready
set /a TRIES+=1
if %TRIES% geq 60 goto api_failed
ping -n 3 127.0.0.1 >nul
goto wait_api

:api_ready
echo Local API is running.
"%ADB%" -s %PHONE% reverse tcp:5001 tcp:5001
if errorlevel 1 goto reverse_failed
rem ---- A damaged debug APK stops the build, so make it again ----
if exist "build\app\outputs\apk\debug" rmdir /s /q "build\app\outputs\apk\debug"
if exist "build\app\outputs\flutter-apk\app-debug.apk" del /q "build\app\outputs\flutter-apk\app-debug.apk"
if exist "build\app\intermediates\incremental\packageDebug" rmdir /s /q "build\app\intermediates\incremental\packageDebug"
start "Phone connection" /min connect_phone.bat
echo Building and installing the app. The first build can take several minutes.
call flutter run -d %PHONE% --dart-define=VOICE_SALES_API_BASE_URL=http://127.0.0.1:5001/supplierconnect-ead23/us-central1/api
goto end

:check_device
set "SERIAL=%~1"
if "%SERIAL:~0,9%"=="emulator-" goto :eof
if "%~2"=="device" set "PHONE=%SERIAL%"
if "%~2"=="unauthorized" set "WAITING=1"
goto :eof

:not_allowed
echo Your phone is connected but has not allowed this laptop.
echo Unlock the phone, tap Allow on "Allow USB debugging?", then run this again.
goto end

:no_phone
echo No phone found.
echo 1. On the phone, open Settings, About phone, and tap Build number 7 times.
echo 2. In Developer options, turn on USB debugging.
echo 3. Set the USB mode to File transfer, reconnect the cable and tap Allow.
echo Then run this again.
goto end

:api_failed
echo The local API did not start within 2 minutes. Read the error in its window.
goto end

:reverse_failed
echo Could not share the API with the phone. Reconnect the cable and run this again.

:end
echo.
pause
