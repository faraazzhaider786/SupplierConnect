@echo off
setlocal
title Supplier Connect - live check
cd /d "%~dp0"
echo Testing the deployed backend with the demo accounts...
node functions\scripts\liveCheck.js
echo.
if not defined NO_PAUSE pause
