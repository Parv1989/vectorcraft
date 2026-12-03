@echo off
setlocal
call "C:\Program Files\Microsoft Visual Studio\2022\Community\Common7\Tools\VsDevCmd.bat" -arch=x64 -host_arch=x64
if errorlevel 1 exit /b %ERRORLEVEL%
set "PATH=C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x64;%PATH%"
cd /d "D:\ArtCraft\vectorcraft\vectorcraft"
powershell -NoProfile -ExecutionPolicy Bypass -File "packaging\windows\package.ps1" -Arch x64
exit /b %ERRORLEVEL%
