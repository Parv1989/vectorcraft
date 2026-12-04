@echo off
setlocal EnableExtensions
title VectorCraft - Release EXE and MSI Builder

echo.
echo ============================================================
echo                 VECTORCRAFT RELEASE BUILDER
echo ============================================================
echo.
echo This will build the x64 Release binaries, MSI installer,
echo and portable ZIP using the project's official packaging script.
echo.
echo Output folder: %~dp0dist\release
echo.
echo Please close any running VectorCraft build process first.
echo.

cd /d "%~dp0"
if errorlevel 1 goto :failed

if not exist "packaging\windows\build-x64-local.cmd" (
    echo [ERROR] Official Windows packaging script was not found.
    goto :failed
)

echo [1/2] Starting official x64 packaging process...
echo.

call "packaging\windows\build-x64-local.cmd"
set "BUILD_EXIT=%ERRORLEVEL%"

echo.
if not "%BUILD_EXIT%"=="0" (
    echo ============================================================
    echo BUILD FAILED - Exit code: %BUILD_EXIT%
    echo Check the error messages above.
    echo ============================================================
    goto :failed
)

echo ============================================================
echo BUILD COMPLETED SUCCESSFULLY
echo ============================================================
echo.
echo Check the generated files in:
echo %~dp0dist\release
echo.
echo Expected outputs:
echo   vectorcraft-*-windows-x64.msi
echo   vectorcraft-*-windows-x64-portable.zip
echo.
echo The release EXE files are also staged under:
echo   target\x86_64-pc-windows-msvc\release
echo.
echo No GitHub release or installer signing credentials are created
echo by this local build. Without signing credentials, files may be unsigned.
echo.
goto :finish

:failed
echo.
echo BUILD DID NOT COMPLETE. Read the error messages above.

:finish
echo.
echo Press any key to close this window...
pause >nul
exit /b
