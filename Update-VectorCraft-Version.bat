@echo off
setlocal EnableExtensions
title VectorCraft - Update Version

echo.
echo ================================================
echo            VECTORCRAFT VERSION UPDATER
echo ================================================
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-VectorCraft-Version.ps1" -ShowCurrent
echo.
set "NEW_VERSION="
set /p "NEW_VERSION=Enter the new version (major.minor.patch): "
if not defined NEW_VERSION goto :invalid

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-VectorCraft-Version.ps1" -Version "%NEW_VERSION%"
if errorlevel 1 goto :failed

echo.
echo Version update completed.
goto :finish

:invalid
echo.
echo [ERROR] A version is required.
goto :failed

:failed
echo.
echo Version update failed. Review the error above.
pause
exit /b 1

:finish
echo.
pause
exit /b 0
