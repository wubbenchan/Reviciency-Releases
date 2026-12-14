@echo off
rem Installs Reviciency for the current user (no administrator rights needed).
rem Double-click this file, or run:  Install-Reviciency.cmd -Channel beta
rem Uses Install-Reviciency.ps1 next to this file, or downloads the newest one from the releases repository.

setlocal
set "SCRIPT=%~dp0Install-Reviciency.ps1"
if not exist "%SCRIPT%" (
    set "SCRIPT=%TEMP%\Install-Reviciency.ps1"
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/wubbenchan/Reviciency-Releases/main/installer/Install-Reviciency.ps1' -OutFile '%TEMP%\Install-Reviciency.ps1'"
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
echo.
pause
