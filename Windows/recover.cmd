@echo off
setlocal
start "" /wait "%~dp0PixelDuet.exe" --recover
exit /b %errorlevel%
