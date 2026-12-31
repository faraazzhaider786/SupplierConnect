@echo off
setlocal
title Supplier Connect - deploy
cd /d "%~dp0"
set "RESULT=0"

echo Installing backend packages...
call npm --prefix functions install
if errorlevel 1 goto failed

node functions\scripts\deploy_vercel.js
if errorlevel 1 goto failed

echo.
echo Updating the database rules...
call firebase deploy --only firestore --project supplierconnect-ead23
if errorlevel 1 echo WARNING: database rules were not updated. Notifications may not load.

echo.
echo Building the release app...
call flutter build apk --release
if errorlevel 1 goto failed
copy /y "build\app\outputs\flutter-apk\app-release.apk" "%USERPROFILE%\Desktop\SupplierConnect.apk" >nul

set "ADB=C:\Android\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=adb"
"%ADB%" install -r "build\app\outputs\flutter-apk\app-release.apk"
if errorlevel 1 echo The app was not installed. Copy SupplierConnect.apk from the Desktop to your phone.

echo.
echo DONE. The app is on your Desktop as SupplierConnect.apk
goto end

:failed
echo.
echo Something failed. Send a screenshot of this window.
set "RESULT=1"

:end
echo.
if not defined NO_PAUSE pause
exit /b %RESULT%
