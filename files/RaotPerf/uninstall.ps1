# RAOT Performance Fix - uninstaller (lives in <game>\RaotPerf\)
param([switch]$Unattended)
$ErrorActionPreference = 'Stop'
$StateDir = $PSScriptRoot
$Game = Split-Path -Parent $StateDir
$ManifestPath = Join-Path $StateDir 'manifest.json'
# The other package that can share MelonLoader with this one.
$OtherManifestPath = Join-Path $Game 'RaotRifle\manifest.json'

function Say([string]$msg, [string]$color = 'Gray') { Write-Host $msg -ForegroundColor $color }
function Finish([int]$code) {
    if (-not $Unattended) { Write-Host ''; [void](Read-Host 'Press Enter to close') }
    exit $code
}

Say ''
Say 'RAOT Performance Fix - uninstaller' 'Cyan'
Say '----------------------------------' 'Cyan'
Set-Location -LiteralPath $Game

if (-not (Test-Path -LiteralPath $ManifestPath)) {
    Say "manifest.json was not found in $StateDir, so the install cannot be undone automatically." 'Red'
    Finish 1
}
$m = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
Say "Game folder: $Game" 'White'

$running = @(Get-Process raot -ErrorAction SilentlyContinue | Where-Object {
    try { $_.Path -and ((Split-Path -Parent $_.Path) -ieq $Game) } catch { $false }
})
if ($running.Count -gt 0) { Say 'RAOT is running from this folder. Close the game and run the uninstaller again.' 'Red'; Finish 1 }

if (-not $Unattended) {
    $a = Read-Host 'Remove RAOT Performance Fix and restore the original files? [Y/n]'
    if ($a -and $a.Trim().ToLower().StartsWith('n')) { Say 'Nothing was changed.'; Finish 0 }
}

# If the other package is still installed it keeps MelonLoader: hand MelonLoader, its loader DLL, the settings
# file and the shared folders over to it, so whichever package is removed last removes them.
if (Test-Path -LiteralPath $OtherManifestPath) {
    $o = Get-Content -LiteralPath $OtherManifestPath -Raw | ConvertFrom-Json
    $proxy = $m.proxyName
    if ($m.mlInstalled) {
        $o.mlInstalled = $true
        $o.proxyName = $proxy
        if ($proxy -and (@($m.added) -contains $proxy)) {
            $o.added = @(@($o.added) + $proxy | Select-Object -Unique)
            $m.added = @(@($m.added) | Where-Object { $_ -ne $proxy })
        }
        if ($proxy -and (@($m.replaced) -contains $proxy)) {
            $src = Join-Path (Join-Path $Game $m.backupDir) $proxy
            $dst = Join-Path (Join-Path $Game $o.backupDir) $proxy
            if (Test-Path -LiteralPath $src) { New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null; Move-Item -LiteralPath $src -Destination $dst -Force }
            $o.replaced = @(@($o.replaced) + $proxy | Select-Object -Unique)
            $m.replaced = @(@($m.replaced) | Where-Object { $_ -ne $proxy })
        }
        if ($m.mlFolderBackup -and -not $o.mlFolderBackup) {
            $src = Join-Path $Game $m.mlFolderBackup
            $rel = Join-Path $o.backupDir 'MelonLoader'
            if (Test-Path -LiteralPath $src) {
                New-Item -ItemType Directory -Force -Path (Join-Path $Game $o.backupDir) | Out-Null
                Move-Item -LiteralPath $src -Destination (Join-Path $Game $rel)
                $o.mlFolderBackup = $rel
            }
        }
        $m.mlInstalled = $false
    }
    if (-not $m.prefsExisted) { $o.prefsExisted = $false; $m.prefsExisted = $true }
    $o.dirsBefore = @(@($o.dirsBefore) | Where-Object { @($m.dirsBefore) -contains $_ })
    $m.dirsBefore = @('Mods', 'Plugins', 'UserLibs', 'UserData')
    ($o | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $OtherManifestPath -Encoding UTF8
    Say 'MelonLoader is kept because RaotRifle is still installed.' 'White'
}

$errors = 0
function Remove-Rel([string]$rel) {
    $p = Join-Path $Game $rel
    if (Test-Path -LiteralPath $p) {
        try { Remove-Item -LiteralPath $p -Recurse -Force } catch { $script:errors++; Say ("Could not remove " + $rel + ': ' + $_.Exception.Message) 'Yellow' }
    }
}

# 1) files this package added (its own folder goes last)
foreach ($rel in @($m.added)) {
    if ($rel -and -not $rel.StartsWith('RaotPerf\')) { Remove-Rel $rel }
}

# 2) MelonLoader, if this package installed it
if ($m.mlInstalled) {
    Remove-Rel 'MelonLoader'
    Remove-Rel 'UserData\MelonStartScreen'
    if ($m.mlFolderBackup) {
        $bk = Join-Path $Game $m.mlFolderBackup
        if (Test-Path -LiteralPath $bk) { Move-Item -LiteralPath $bk -Destination (Join-Path $Game 'MelonLoader') }
    }
}
# the settings file, if it did not exist before the install
if (-not $m.prefsExisted) { Remove-Rel 'UserData\MelonPreferences.cfg' }
# subfolders of added files, if they are empty now
foreach ($rel in @($m.added)) {
    if (-not $rel) { continue }
    $dir = Split-Path -Parent (Join-Path $Game $rel)
    if ($dir -and ($dir -ne $Game) -and (Test-Path -LiteralPath $dir) -and -not (Get-ChildItem -LiteralPath $dir -Force)) {
        if ((Split-Path -Parent $dir) -ne $Game) { Remove-Item -LiteralPath $dir -Force }
    }
}
# folders created by the install or by MelonLoader, if they are empty now
foreach ($d in @('Mods', 'Plugins', 'UserLibs', 'UserData')) {
    $p = Join-Path $Game $d
    if ((@($m.dirsBefore) -notcontains $d) -and (Test-Path -LiteralPath $p) -and -not (Get-ChildItem -LiteralPath $p -Force)) {
        Remove-Item -LiteralPath $p -Force
    }
}

# 3) restore the files this package replaced
foreach ($rel in @($m.replaced)) {
    if (-not $rel) { continue }
    $bk = Join-Path (Join-Path $Game $m.backupDir) $rel
    if (Test-Path -LiteralPath $bk) {
        try { Copy-Item -LiteralPath $bk -Destination (Join-Path $Game $rel) -Force }
        catch { $errors++; Say ("Could not restore " + $rel + ': ' + $_.Exception.Message) 'Yellow' }
    } else { $errors++; Say "Backup of $rel is missing." 'Yellow' }
}

# 4) graphics jobs line in raot_Data\boot.config
if ($m.bootJobsAdded) {
    $boot = Join-Path $Game 'raot_Data\boot.config'
    if (Test-Path -LiteralPath $boot) {
        try {
            $text = [IO.File]::ReadAllText($boot)
            $text = [regex]::Replace($text, '(?m)^gfx-enable-gfx-jobs=1\r?\n?', '')
            $bk = Join-Path (Join-Path $Game $m.backupDir) 'raot_Data\boot.config'
            if ((Test-Path -LiteralPath $bk) -and ([IO.File]::ReadAllText($bk) -eq $text)) { Copy-Item -LiteralPath $bk -Destination $boot -Force }
            else { [IO.File]::WriteAllText($boot, $text, (New-Object System.Text.UTF8Encoding($false))) }
        } catch { $errors++; Say ('Could not edit raot_Data\boot.config: ' + $_.Exception.Message) 'Yellow' }
    }
}

# 5) desktop shortcut
if ($m.shortcut -and (Test-Path -LiteralPath $m.shortcut)) { Remove-Item -LiteralPath $m.shortcut -Force -ErrorAction SilentlyContinue }

if ($errors -gt 0) {
    Say ''
    Say "$errors item(s) could not be undone; the RaotPerf folder (with the backups) was kept." 'Yellow'
    Finish 1
}

# log files written by the mod
foreach ($f in @(Get-ChildItem -LiteralPath $Game -File -Filter 'RaotPerf_*' -ErrorAction SilentlyContinue)) {
    if ($f.Extension -eq '.log' -or $f.Extension -eq '.txt') { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
}

# 6) this folder (backups included)
try { Remove-Item -LiteralPath $StateDir -Recurse -Force } catch { Say 'The RaotPerf folder could not be removed; you can delete it by hand.' 'Yellow' }
Say ''
Say 'RAOT Performance Fix was removed and the original files were restored.' 'Green'
Finish 0
