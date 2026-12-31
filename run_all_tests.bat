@echo off
setlocal
title Supplier Connect - all tests
cd /d "%~dp0"
if not exist test_results mkdir test_results
set "OUT=%~dp0test_results"
echo Results are saved in test_results. Nothing here touches your live data.
del /q "%OUT%\*.txt" "%OUT%\*.json" 2>nul

echo [1/5] Tool versions
(echo Date: %DATE% %TIME%& call node -v& call java -version& call firebase --version& call flutter --version) > "%OUT%\environment.txt" 2>&1

echo [2/5] Backend unit and integration tests
call npm --prefix functions install > "%OUT%\npm_install.txt" 2>&1
pushd functions
call node --test --experimental-test-coverage > "%OUT%\backend_tests.txt" 2>&1
popd

echo [3/5] Flutter code check
call flutter pub get > "%OUT%\flutter_analyze.txt" 2>&1
call flutter analyze >> "%OUT%\flutter_analyze.txt" 2>&1

echo [4/5] Flutter tests on five screen sizes. This takes a few minutes.
call flutter test --reporter expanded > "%OUT%\flutter_tests.txt" 2>&1

echo [5/5] System, security, reliability and performance tests on the Firebase emulators
call firebase emulators:exec --only auth,firestore --project supplierconnect-ead23 "npm --prefix functions run test:suites" > "%OUT%\emulator_tests.txt" 2>&1

echo done > "%OUT%\finished.txt"
echo.
findstr /b /c:"# pass" /c:"# fail" "%OUT%\backend_tests.txt" "%OUT%\emulator_tests.txt"
echo.
echo FINISHED. 
if not defined NO_PAUSE pause
