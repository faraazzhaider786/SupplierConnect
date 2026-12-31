@echo off
setlocal
title Supplier Connect - demo data
cd /d "%~dp0"
echo This adds demo shops, wholesalers, products and sales to your LIVE database.
echo Your own accounts and records are not changed.
echo To delete the demo data later: node functions\scripts\seedDemoData.js --remove
echo.
node functions\scripts\seedDemoData.js
echo.
choice /m "Write this demo data now"
if errorlevel 2 goto end
node functions\scripts\seedDemoData.js --apply
if errorlevel 1 goto end
echo.
echo The logins are in demo_accounts.txt. Keep that file private.
:end
echo.
if not defined NO_PAUSE pause
