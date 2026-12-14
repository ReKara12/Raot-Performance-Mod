# RAOT Performance Fix (DirectX 11) - installer
# Usage: double-click Install.bat (or: install.ps1 [-GamePath <folder>] [-Unattended] [-Shortcut])
param(
    [string]$GamePath,
    [switch]$Unattended,
    [switch]$Shortcut,
    [int]$InputMergeHz = 500,
    [int]$GraphicsJobs = 1
)
$ErrorActionPreference = 'Stop'
$Version = '0.7.1'
$PkgRoot = Split-Path -Parent $PSScriptRoot
$Payload = Join-Path $PkgRoot 'files'
$ModFiles = @('Mods\RaotPerf.dll', 'RaotPerfNative.dll', 'Mods\RaotMerge.dll', 'Mods\RaotMerge\City.rmerge', 'Mods\RaotMerge\CrystalCave.rmerge', 'Mods\RaotMerge\ForestTraining.rmerge', 'Mods\RaotMerge\Slums.rmerge', 'Mods\RaotMerge\UtgardCastle.rmerge', 'Play_RAOT_PerfFix.bat', 'RaotPerf\Uninstall.bat', 'RaotPerf\uninstall.ps1')
# Files of older versions of this mod: removed on install, backed up unless this installer added them
$LegacyFiles = @('Mods\RaotDx12Fix.dll', 'RaotFGNative.dll')
$ProxyNames = @('version.dll', 'winhttp.dll', 'winmm.dll')

function Say([string]$msg, [string]$color = 'Gray') { Write-Host $msg -ForegroundColor $color }
function Finish([int]$code) {
    if (-not $Unattended) { Write-Host ''; [void](Read-Host 'Press Enter to close') }
    exit $code
}
function Ask([string]$question, [bool]$default) {
    if ($Unattended) { return $default }
    $suffix = '[y/N]'
    if ($default) { $suffix = '[Y/n]' }
    while ($true) {
        $a = Read-Host "$question $suffix"
        if ([string]::IsNullOrWhiteSpace($a)) { return $default }
        $a = $a.Trim().ToLower()
        if ($a -eq 'y' -or $a -eq 'yes') { return $true }
        if ($a -eq 'n' -or $a -eq 'no') { return $false }
    }
}
function Test-GameDir([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return $false }
    return (Test-Path -LiteralPath (Join-Path $p 'raot.exe')) -and
           (Test-Path -LiteralPath (Join-Path $p 'GameAssembly.dll')) -and
           (Test-Path -LiteralPath (Join-Path $p 'UnityPlayer.dll'))
}
function Get-Product([string]$file) {
    try { return (Get-Item -LiteralPath $file).VersionInfo.ProductName } catch { return $null }
}

Say ''
Say "RAOT Performance Fix (DirectX 11) v$Version - installer" 'Cyan'
Say '----------------------------------------' 'Cyan'

# --- package check (running from inside a zip leaves the payload behind) ---
$missing = @()
foreach ($f in @('version.dll', 'MelonLoader\MelonLoader.dll') + $ModFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $Payload $f))) { $missing += $f }
}
if ($missing.Count -gt 0) {
    Say 'Some package files are missing. Extract the whole zip to a folder first, then run Install.bat from there.' 'Red'
    Say ('Missing: ' + ($missing -join ', ')) 'DarkGray'
    Finish 1
}

# --- find the game folder ---
$Game = $null
$candidates = @()
if ($GamePath) { $candidates += $GamePath.Trim('"', ' ') }
$candidates += $PkgRoot
$candidates += (Split-Path -Parent $PkgRoot)
foreach ($c in $candidates) {
    if (Test-GameDir $c) { $Game = (Resolve-Path -LiteralPath $c).Path; break }
}
if (-not $Game -and -not $Unattended) {
    Say 'Select your RAOT game folder (the folder that contains raot.exe).'
    $sel = $null
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Select the RAOT folder (it contains raot.exe)'
        $dlg.ShowNewFolderButton = $false
        if ($dlg.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) { $sel = $dlg.SelectedPath }
        $owner.Dispose()
    } catch { }
    if (-not $sel) { $sel = Read-Host 'Or paste the full path of the RAOT folder' }
    if ($sel) { $sel = $sel.Trim('"', ' ') }
    if (Test-GameDir $sel) { $Game = (Resolve-Path -LiteralPath $sel).Path }
}
if (-not $Game) {
    Say 'raot.exe, GameAssembly.dll and UnityPlayer.dll were not found in that folder.' 'Red'
    Say 'Run the installer again and pick the folder that contains raot.exe.'
    Finish 1
}
Say "Game folder: $Game" 'White'

# --- MelonLoader 0.5.7 can't start from a path with non-English letters (e.g. Masaüstü):
#     it stops with "String conversion error: Illegal byte sequence" ---
$bad = ($Game.ToCharArray() | Where-Object { [int]$_ -gt 127 } | Select-Object -Unique) -join ' '
if ($bad) {
    Say "The game folder path has letters MelonLoader can't handle: $bad" 'Red'
    Say 'Move the raot folder to a path with only English letters, outside OneDrive (for example C:\Games\raot),'
    Say 'then run Install.bat again.'
    Finish 1
}
if ($Game -match '\\OneDrive') {
    Say 'Warning: the game is in a OneDrive folder. OneDrive can lock or remove mod files while it syncs.' 'Yellow'
    Say 'If the game has problems, move the raot folder outside OneDrive (for example C:\Games\raot).' 'Yellow'
}
Set-Location -LiteralPath $Game

# --- game version (built and tested for RAOT on Unity 2019.4) ---
$unity = (Get-Item -LiteralPath (Join-Path $Game 'UnityPlayer.dll')).VersionInfo.FileVersion
if ($unity -and -not $unity.StartsWith('2019.4')) {
    Say "Warning: this game build uses Unity $unity. The mod was made for RAOT on Unity 2019.4 (game v2.086)." 'Yellow'
    if (-not (Ask 'Install anyway?' $false)) { Finish 1 }
}

# --- the game must be closed ---
function Get-GameProcess {
    @(Get-Process raot -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and ((Split-Path -Parent $_.Path) -ieq $Game) } catch { $false }
    })
}
while ((Get-GameProcess).Count -gt 0) {
    if ($Unattended) { Say 'RAOT is running from this folder. Close it and run the installer again.' 'Red'; Finish 1 }
    Say 'RAOT is running from this folder. Close the game, then press Enter (or type Q to cancel).' 'Yellow'
    $a = Read-Host
    if ($a -and $a.Trim().ToLower() -eq 'q') { Finish 1 }
}

# --- write access (games under Program Files need admin rights) ---
try {
    $probe = Join-Path $Game '.raotperf_write_test'
    [IO.File]::WriteAllText($probe, 'x'); Remove-Item -LiteralPath $probe -Force
} catch {
    Say 'Windows did not allow writing to the game folder.' 'Red'
    Say 'Right-click Install.bat and choose "Run as administrator".'
    Finish 1
}

# --- previous install of this mod (update) ---
$StateDir = Join-Path $Game 'RaotPerf'
$ManifestPath = Join-Path $StateDir 'manifest.json'
$m = $null
if (Test-Path -LiteralPath $ManifestPath) {
    try { $m = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json } catch { $m = $null }
}
if ($m) {
    Say "Updating the existing install (v$($m.version))." 'White'
    $manifest = [ordered]@{
        version = $Version; installedAt = (Get-Date).ToString('s'); proxyName = $m.proxyName
        mlInstalled = [bool]$m.mlInstalled; mlFolderBackup = $m.mlFolderBackup; backupDir = $m.backupDir
        added = @($m.added); replaced = @($m.replaced); dirsBefore = @($m.dirsBefore)
        prefsExisted = [bool]$m.prefsExisted; shortcut = $m.shortcut; bootJobsAdded = [bool]$m.bootJobsAdded
    }
} else {
    $before = @()
    foreach ($d in @('Mods', 'Plugins', 'UserLibs', 'UserData')) { if (Test-Path -LiteralPath (Join-Path $Game $d)) { $before += $d } }
    $manifest = [ordered]@{
        version = $Version; installedAt = (Get-Date).ToString('s'); proxyName = $null
        mlInstalled = $false; mlFolderBackup = $null; backupDir = ('RaotPerf\backup\' + (Get-Date).ToString('yyyyMMdd-HHmmss'))
        added = @(); replaced = @(); dirsBefore = $before
        prefsExisted = (Test-Path -LiteralPath (Join-Path $Game 'UserData\MelonPreferences.cfg')); shortcut = $null; bootJobsAdded = $false
    }
}
$BackupDir = Join-Path $Game $manifest.backupDir
function Save-Manifest {
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
    ($manifest | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $ManifestPath -Encoding UTF8
}
function Backup-Path([string]$rel) {
    $src = Join-Path $Game $rel
    $dst = Join-Path $BackupDir $rel
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
    Copy-Item -LiteralPath $src -Destination $dst -Force
}
function Install-File([string]$srcRel, [string]$dstRel) {
    $src = Join-Path $Payload $srcRel
    $dst = Join-Path $Game $dstRel
    $known = ($manifest.added -contains $dstRel) -or ($manifest.replaced -contains $dstRel)
    if (-not $known) {
        if (Test-Path -LiteralPath $dst) { Backup-Path $dstRel; $manifest.replaced = @($manifest.replaced) + $dstRel }
        else { $manifest.added = @($manifest.added) + $dstRel }
    }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
    Copy-Item -LiteralPath $src -Destination $dst -Force
    Unblock-File -LiteralPath $dst -ErrorAction SilentlyContinue
}

# Sets one setting of this mod in UserData\MelonPreferences.cfg (MelonLoader keeps it from then on).
function Set-ModPref([string]$key, [string]$value) {
    $cfg = Join-Path $Game 'UserData\MelonPreferences.cfg'
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $cfg) | Out-Null
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $cfg) { foreach ($x in [IO.File]::ReadAllLines($cfg)) { $lines.Add($x) } }
    $sec = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq '[RaotPerf]') { $sec = $i; break } }
    if ($sec -lt 0) {
        if ($lines.Count -gt 0) { $lines.Add('') }
        $lines.Add('[RaotPerf]'); $lines.Add("$key = $value")
    } else {
        $end = $lines.Count
        for ($i = $sec + 1; $i -lt $lines.Count; $i++) { if ($lines[$i].TrimStart().StartsWith('[')) { $end = $i; break } }
        $found = $false
        for ($i = $sec + 1; $i -lt $end; $i++) {
            if ($lines[$i] -match ('^\s*' + [regex]::Escape($key) + '\s*=')) { $lines[$i] = "$key = $value"; $found = $true; break }
        }
        if (-not $found) { $lines.Insert($sec + 1, "$key = $value") }
    }
    [IO.File]::WriteAllLines($cfg, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

# Unity "graphics jobs": spreads rendering work over the CPU's idle worker threads. One line in
# raot_Data\boot.config, read when the game starts. The uninstaller removes exactly that line.
$JobsLine = 'gfx-enable-gfx-jobs=1'
function Set-GraphicsJobs([bool]$on) {
    $boot = Join-Path $Game 'raot_Data\boot.config'
    if (-not (Test-Path -LiteralPath $boot)) { if ($on) { Say 'Note: raot_Data\boot.config was not found, so graphics jobs were not enabled.' 'Yellow' }; return }
    $text = [IO.File]::ReadAllText($boot)
    if (-not $on) {
        if ($manifest.bootJobsAdded) {
            $text = [regex]::Replace($text, '(?m)^' + [regex]::Escape($JobsLine) + '\r?\n?', '')
            [IO.File]::WriteAllText($boot, $text, (New-Object System.Text.UTF8Encoding($false)))
            $manifest.bootJobsAdded = $false
        }
        return
    }
    if ($text -match '(?m)^\s*gfx-enable-gfx-jobs\s*=') {
        if (-not $manifest.bootJobsAdded) { Say 'Note: boot.config already sets gfx-enable-gfx-jobs; it was left as it is.' 'Yellow' }
        return
    }
    Backup-Path 'raot_Data\boot.config'
    $nl = "`n"
    if ($text.Contains("`r`n")) { $nl = "`r`n" }
    if ($text.Length -gt 0 -and -not $text.EndsWith("`n")) { $text += $nl }
    $text += $JobsLine + $nl
    [IO.File]::WriteAllText($boot, $text, (New-Object System.Text.UTF8Encoding($false)))
    $manifest.bootJobsAdded = $true
}

# --- MelonLoader 0.5.7 ---
$proxy = $null
foreach ($n in $ProxyNames) {
    if ((Get-Product (Join-Path $Game $n)) -eq 'MelonLoader') { $proxy = $n; break }
}
$mlDll = Join-Path $Game 'MelonLoader\MelonLoader.dll'
$mlVer = $null
if (Test-Path -LiteralPath $mlDll) { $mlVer = (Get-Item -LiteralPath $mlDll).VersionInfo.FileVersion }

$installML = $true
if ($proxy -and $mlVer -eq '0.5.7') {
    $installML = $false
    $manifest.proxyName = $proxy
    Say 'MelonLoader 0.5.7 is already installed; keeping it.' 'Green'
    # Put back any missing MelonLoader file.
    $mlSrc = Join-Path $Payload 'MelonLoader'
    $fixed = 0
    foreach ($fi in (Get-ChildItem -LiteralPath $mlSrc -Recurse -File)) {
        $dst = Join-Path (Join-Path $Game 'MelonLoader') $fi.FullName.Substring($mlSrc.Length + 1)
        if (-not (Test-Path -LiteralPath $dst)) {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
            Copy-Item -LiteralPath $fi.FullName -Destination $dst
            Unblock-File -LiteralPath $dst -ErrorAction SilentlyContinue
            $fixed++
        }
    }
    if ($fixed -gt 0) { Say "Repaired MelonLoader: restored $fixed missing file(s)." 'Yellow' }
} else {
    if ($proxy -and $mlVer) {
        Say "MelonLoader $mlVer is installed. This mod needs MelonLoader 0.5.7." 'Yellow'
        Say 'Replacing it backs up your current MelonLoader; mods made for other versions may stop loading.' 'Yellow'
        if (-not (Ask 'Replace it with the bundled MelonLoader 0.5.7?' $false)) { Say 'Nothing was changed.'; Finish 1 }
    }
    if (-not $proxy) {
        foreach ($n in $ProxyNames) {
            if (-not (Test-Path -LiteralPath (Join-Path $Game $n))) { $proxy = $n; break }
        }
    }
    if (-not $proxy) {
        Say 'version.dll, winhttp.dll and winmm.dll are all taken by other tools, so MelonLoader cannot be added.' 'Red'
        Finish 1
    }
}

Save-Manifest
try {
    if ($installML) {
        Say 'Installing MelonLoader 0.5.7...'
        $mlDir = Join-Path $Game 'MelonLoader'
        if (Test-Path -LiteralPath $mlDir) {
            if (-not $manifest.mlInstalled -and -not $manifest.mlFolderBackup) {
                New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
                Move-Item -LiteralPath $mlDir -Destination (Join-Path $BackupDir 'MelonLoader')
                $manifest.mlFolderBackup = (Join-Path $manifest.backupDir 'MelonLoader')
            } else {
                Remove-Item -LiteralPath $mlDir -Recurse -Force
            }
        }
        Copy-Item -LiteralPath (Join-Path $Payload 'MelonLoader') -Destination $mlDir -Recurse -Force
        Get-ChildItem -LiteralPath $mlDir -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
        Install-File 'version.dll' $proxy
        $manifest.proxyName = $proxy
        $manifest.mlInstalled = $true
        Save-Manifest
    }

    Say 'Installing the mod...'
    foreach ($f in $ModFiles) { Install-File $f $f }
    foreach ($f in $LegacyFiles) {
        $p = Join-Path $Game $f
        if (-not (Test-Path -LiteralPath $p)) { continue }
        if ($manifest.added -contains $f) { $manifest.added = @($manifest.added | Where-Object { $_ -ne $f }) }
        elseif ($manifest.replaced -notcontains $f) { Backup-Path $f; $manifest.replaced = @($manifest.replaced) + $f }
        Remove-Item -LiteralPath $p -Force
        Say "Removed old file: $f" 'DarkGray'
    }
    Set-ModPref 'RawInputMergeHz' ([string]$InputMergeHz)
    $manifest.inputMergeHz = $InputMergeHz
    Set-GraphicsJobs ($GraphicsJobs -gt 0)
    Save-Manifest
} catch {
    Save-Manifest
    Say ('Install failed: ' + $_.Exception.Message) 'Red'
    Say 'Run RaotPerf\Uninstall.bat in the game folder to undo the partial install (if it exists), then try again.'
    Finish 1
}

# --- notes about other tools ---
$others = @(Get-ChildItem -LiteralPath (Join-Path $Game 'Mods') -Filter *.dll -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'RaotPerf.dll' -and $_.Name -ne 'RaotMerge.dll' })
if ($others.Count -gt 0) {
    Say ''
    Say ('Note: MelonLoader also loads the other DLLs in the Mods folder: ' + (($others | ForEach-Object { $_.Name }) -join ', ')) 'Yellow'
}

# --- desktop shortcut ---
$wantShortcut = $Shortcut.IsPresent
if (-not $Unattended -and -not $manifest.shortcut) { $wantShortcut = Ask 'Create a desktop shortcut?' $true }
if ($wantShortcut) {
    try {
        $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'RAOT (Performance Fix).lnk'
        $ws = New-Object -ComObject WScript.Shell
        $s = $ws.CreateShortcut($lnk)
        $s.TargetPath = Join-Path $Game 'Play_RAOT_PerfFix.bat'
        $s.WorkingDirectory = $Game
        $s.IconLocation = (Join-Path $Game 'raot.exe') + ',0'
        $s.WindowStyle = 7
        $s.Description = 'RAOT with the Performance Fix mods (DirectX 11)'
        $s.Save()
        $manifest.shortcut = $lnk
        Save-Manifest
        Say "Shortcut created: $lnk" 'Green'
    } catch { Say ('Could not create the shortcut: ' + $_.Exception.Message) 'Yellow' }
}

Say ''
Say "Done. RAOT Performance Fix (DirectX 11) v$Version is installed." 'Green'
Say 'Mods: RaotPerf (CPU fixes) and RaotMerge (mesh merging). F8 in game shows the FPS and the active optimizations.'
if ($InputMergeHz -gt 0) { Say "Raw mouse input merging: on (at most $InputMergeHz messages per second reach the game; no movement is lost)." }
else { Say 'Raw mouse input merging: off (the game receives every raw mouse message).' }
if ($manifest.bootJobsAdded) { Say 'Graphics jobs: on (one line in raot_Data\boot.config).' }
Say ''
Say 'Start the game with Play_RAOT_PerfFix.bat in the game folder (or the desktop shortcut).'
Say 'First launch: MelonLoader prepares the game once. It needs an internet connection and can take'
Say 'a few minutes; a console window shows the progress. Later launches start normally.'
Say 'To remove the mod, run RaotPerf\Uninstall.bat in the game folder.'
Finish 0
