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

Download the release zip, close RAOT, run `Install.bat` and pick the folder that contains `raot.exe`.
Start the game with `Play_RAOT_PerfFix.bat`. To remove it, run `RaotPerf\Uninstall.bat` in the game folder.

Settings are in `UserData\MelonPreferences.cfg` under `[RaotPerf]` and `[RaotMerge]`.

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
- `installer/`: install and uninstall scripts used in the release package

The `.rmerge` map data used by RaotMerge is shipped in the release package.
