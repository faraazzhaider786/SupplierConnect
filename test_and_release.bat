@echo off
setlocal
title Supplier Connect - test and release
cd /d "%~dp0"
set "NO_PAUSE=1"
echo STEP 1 of 4: all tests. The release stops here if any test fails.
call run_all_tests.bat
node functions\scripts\checkResults.js
if errorlevel 1 goto stopped

echo.
echo STEP 2 of 4: demo data for the live database
call populate_database.bat

echo.
echo STEP 3 of 4: deploy the backend and rules, and build the new APK
call deploy_vercel.bat
if errorlevel 1 goto stopped

echo.
echo STEP 4 of 4: check the live app
call check_live_app.bat
echo.
echo ALL STEPS FINISHED. Go back to Claude and say it is done.
goto end

:stopped
echo.
echo STOPPED. Nothing after this step was done.
:end
echo.
pause
