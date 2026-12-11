@echo off
REM RAOT Performance Fix - starts RAOT in DirectX 11 with the mods (MelonLoader).
cd /d "%~dp0"
if not exist "%~dp0raot.exe" (
  echo This file must be in the RAOT folder, next to raot.exe.
  pause
  exit /b 1
)
if exist "%~dp0MelonLoader\Managed\Assembly-CSharp.dll" (
  start "" /D "%~dp0" "%~dp0raot.exe" --melonloader.hideconsole --melonloader.disablestartscreen
  exit /b 0
)
echo First launch: MelonLoader is preparing the game. This needs an internet connection
echo and can take a few minutes. The MelonLoader console shows the progress.
echo Later launches start normally.
start "" /D "%~dp0" "%~dp0raot.exe"
timeout /t 10 >nul
