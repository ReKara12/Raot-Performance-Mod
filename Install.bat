@echo off
REM RAOT Performance Fix - installer. Double-click to install.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\install.ps1" %*
