# RAOT Performance Mod

MelonLoader mods that make RAOT v2.086 run smoother on DirectX 11.
Game logic and network data are not changed, so you can play with normal RAOT players.

Not affiliated with the RAOT team.

## What it does

**RaotPerf**
- Filters mouse and cursor window messages the game doesn't need while playing
- Merges raw mouse input (max 500/s reach the game, no movement lost)
- Runs the UI scaler every 16th frame during gameplay
- Turns off camera mouse raycasts during gameplay
- 64 MB texture upload buffer, Unity graphics jobs on
- Network thread polls every 5 ms instead of 15 ms
- F8 shows FPS and which optimizations are active

**RaotMerge**
- Merges thousands of small static meshes on City, UtgardCastle, ForestTraining, Slums and CrystalCave. Looks the same, draws much faster.

## Install

1. Close RAOT.
2. Click **Code → Download ZIP** on this page.
3. Extract the zip to a new folder (not into the game folder).
4. Run `Install.bat` from that folder and pick the folder that contains `raot.exe`.
   If the game is in Program Files, right-click `Install.bat` → Run as administrator.

Start the game with `Play_RAOT_PerfFix.bat` in the game folder (or the desktop shortcut).
The first launch needs internet and takes a few minutes.
To remove it, run `RaotPerf\Uninstall.bat` in the game folder. Türkçe rehber: `BENIOKU.txt`

Settings are in `UserData\MelonPreferences.cfg` under `[RaotPerf]` and `[RaotMerge]`.
Example: `RawInputMergeHz = 0` turns mouse merging off.

## Linux fork

This mod is Windows only. For Linux, check out the Linux fork
[alessiodev-it/Raot-Performance-Mod](https://github.com/alessiodev-it/Raot-Performance-Mod),
a Linux port that runs on BepInEx 6 and uses the same merge data.

## Building

- `src/RaotPerf`, `src/RaotMerge`: C# (.NET Framework 4.7.2), references the game's MelonLoader 0.5.7 assemblies
  ```
  dotnet build -c Release -p:RaotDir="C:\path\to\RAOT"
  ```
- `src/RaotPerfNative`: C++17, CMake
  ```
  cmake -S src/RaotPerfNative -B build -A x64
  cmake --build build --config Release
  ```
- `Install.bat`, `scripts/`, `files/`: the installer and the files it copies into the game folder
  (MelonLoader 0.5.7, the mods and the `.rmerge` map data). See `THIRD_PARTY_NOTICES.txt`.
