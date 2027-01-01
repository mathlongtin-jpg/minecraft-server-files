<# :
@echo off
title Minecraft Granular Installer
color 0A

:: Launch PowerShell (Hidden execution logic)
:: "exit" must stay on the same line: the script may replace this file while it runs.
set "PLAY_BAT=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex (Get-Content -LiteralPath $env:PLAY_BAT | Out-String)" & exit /b
#>

# --- POWERSHELL STARTS HERE ---

# 1. CONFIGURATION
$repoRawUrl = "https://raw.githubusercontent.com/mathlongtin-jpg/minecraft-server-files/main"
$mcPath = "$env:APPDATA\.minecraft"
# The progress bar makes large downloads many times slower.
$ProgressPreference = "SilentlyContinue"

# This installer's own version. Raise it by 1 with EVERY change to this file:
# copies that players kept only replace themselves when the number is higher.
$installerVersion = 4

# 1b. SELF-UPDATE: a copy kept from earlier replaces itself with the newest one and goes on with that.
$newInstaller = $null
if (-not $env:PLAY_UPDATED) {
    $updFile = "$env:TEMP\play-server-update-$PID.bat"
    try {
        Invoke-WebRequest -Uri "$repoRawUrl/docs/Play_Server.bat?t=$(Get-Date -UFormat %s)" -OutFile $updFile -UseBasicParsing -TimeoutSec 20
        $updText = [System.IO.File]::ReadAllText($updFile)
        $updMatch = [regex]::Match($updText, '(?m)^\$installerVersion = (\d+)')
        if ($updMatch.Success -and [int]$updMatch.Groups[1].Value -gt $installerVersion) {
            # Fails on a half or damaged download, so that one is never used.
            if (-not $updText.StartsWith("<# :") -or -not $updText.TrimEnd().EndsWith('Read-Host "Press Enter to finish..."')) { throw "incomplete" }
            [void][scriptblock]::Create($updText)
            $newInstaller = $updText
            try {
                [System.IO.File]::WriteAllBytes($env:PLAY_BAT, [System.IO.File]::ReadAllBytes($updFile))
                Write-Host "The installer updated itself to the newest version." -ForegroundColor Green
            } catch {
                Write-Host "Using the newest installer (this file itself could not be replaced)." -ForegroundColor Yellow
            }
        }
    } catch {
        $newInstaller = $null
        Write-Host "Could not check for a newer installer; going on with this one." -ForegroundColor Yellow
    }
    if (Test-Path -LiteralPath $updFile) { Remove-Item -LiteralPath $updFile -Force -ErrorAction SilentlyContinue }
}
if ($newInstaller) {
    $env:PLAY_UPDATED = "1"
    Start-Sleep -Seconds 2
    iex $newInstaller
    exit
}

# Enable GUI elements
Add-Type -AssemblyName System.Windows.Forms

# Clear screen
Clear-Host
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "             ANALYZING SERVER STATUS...                     " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

try {
    # 2. FETCH CLOUD DATA
    Write-Host "Fetching version info..." -ForegroundColor Gray
    $versionContent = (Invoke-WebRequest -Uri "$repoRawUrl/Versions.txt?t=$(Get-Date -UFormat %s)" -UseBasicParsing).Content
    $linksContent = (Invoke-WebRequest -Uri "$repoRawUrl/Links.txt?t=$(Get-Date -UFormat %s)" -UseBasicParsing).Content
    
    # Parse Versions
    $targetJavaVer = [version]($versionContent -split "`n" | Select-String "Java:").ToString().Split(":")[1].Trim()
    $targetFabricVer = [version]($versionContent -split "`n" | Select-String "Fabric:").ToString().Split(":")[1].Trim()
    $mcLine = $versionContent -split "`n" | Select-String "Minecraft:"
    $targetMcVer = if ($mcLine) { $mcLine.ToString().Split(":")[1].Trim() } else { "26.3" }
    $javaLink = ($linksContent -split "`n" | Select-String "Java_Download:").ToString().Split(":", 2)[1].Trim()

    # Get Master File List
    $serverFilesRaw = (Invoke-WebRequest -Uri "$repoRawUrl/file_list.txt?t=$(Get-Date -UFormat %s)" -UseBasicParsing).Content
    $serverFiles = $serverFilesRaw -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }

    # Files that come from their official download page instead of this repo.
    # OfficialDownloads.txt: file | sha1 | link
    $official = @{}
    $officialRaw = (Invoke-WebRequest -Uri "$repoRawUrl/OfficialDownloads.txt?t=$(Get-Date -UFormat %s)" -UseBasicParsing).Content
    foreach ($l in ($officialRaw -split "`n")) {
        $l = $l.Trim()
        if ($l -eq "" -or $l.StartsWith("#")) { continue }
        $p = $l.Split("|")
        $official[$p[0].Trim()] = @{ Sha1 = $p[1].Trim(); Url = $p[2].Trim() }
    }

} catch {
    Write-Host "`n[ERROR] Could not connect to GitHub!" -ForegroundColor Red
    Write-Host "Check your internet connection."
    Read-Host "Press Enter to exit"
    Exit
}

# ==============================================================================
# PHASE 1: ANALYSIS (The "Deep Scan")
# ==============================================================================

# A. ANALYZE JAVA
$javaStatus = "OK"
$javaActionNeeded = $false
$currentJavaVerStr = "Unknown"
$cmdJava = Get-Command java -ErrorAction SilentlyContinue

if ($cmdJava) {
    $raw = & java -version 2>&1 | Out-String
    $match = [regex]::match($raw, '(\d+\.\d+(\.\d+)?)')
    if ($match.Success) {
        $currJava = [version]$match.Value
        $currentJavaVerStr = $currJava.ToString()
        if ($currJava -lt $targetJavaVer) {
            $javaStatus = "OUTDATED"
            $javaActionNeeded = $true
        }
    }
} else {
    $javaStatus = "MISSING"
    $javaActionNeeded = $true
}

# B. ANALYZE FABRIC
$fabricStatus = "OK"
$fabricActionNeeded = $false
$currentFabricVerStr = "None"
$fabricDirs = Get-ChildItem "$mcPath\versions" -Filter "*fabric*" -ErrorAction SilentlyContinue

# Try to find installed version from folder name
if ($fabricDirs) {
    # Sort by newest
    $latest = $fabricDirs | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    $currentFabricVerStr = $latest.Name # e.g. fabric-loader-0.14.2...
    
    # Need the exact loader + Minecraft version folder (e.g. fabric-loader-0.20.1-26.3)
    $expectedDir = "fabric-loader-$targetFabricVer-$targetMcVer"
    if (-not (Test-Path "$mcPath\versions\$expectedDir")) {
        $fabricStatus = "MISMATCH"
        $fabricActionNeeded = $true
    }
} else {
    $fabricStatus = "MISSING"
    $fabricActionNeeded = $true
}

# C. ANALYZE FILES (Missing vs Extras)
$missingFiles = @()
$extraMods = @()
$extraRes = @()
$extraShaders = @()

# C1. Find Missing
foreach ($file in $serverFiles) {
    $localPath = "$mcPath\$($file.Replace('/', '\'))"
    if (-not (Test-Path $localPath)) {
        $missingFiles += $file
    }
}

# C1b. Replaced mods: an old copy of a mod we ship under a new name would make
# the game refuse to start (two copies of one mod), so remove old copies outright.
# Also removes mods that were dropped from the pack.
$replacedPatterns = @("RequiredMods-*.jar", "rustling_leaves-*.jar", "diorama-*.jar", "isleofberk-fabric-*.jar", "ShoulderSurfing-*.jar", "morphquest-*.jar", "quest-wheel-*.jar", "levelz-rpg-bridge-*.jar", "rpg-weapons-3d-*.jar", "walkers-fabric-*.jar", "craftedcore-fabric-*.jar", "JustQuests-fabric-*.jar", "punchy-moves-*.jar", "skybox-overhaul-*.jar", "elytratrails-*.jar", "elytra_physics-*.jar", "profets_backpack-*.jar")
foreach ($pattern in $replacedPatterns) {
    if (Test-Path "$mcPath\mods") {
        Get-ChildItem "$mcPath\mods" -Filter $pattern | ForEach-Object {
            if ($serverFiles -notcontains "mods/$($_.Name)") {
                Remove-Item $_.FullName -Force
                Write-Host "   Removed old version: $($_.Name)" -ForegroundColor DarkGray
            }
        }
    }
}

# C2. Find Extras (Categorized)
# Helper function to scan a folder and compare with server list
function Get-Extras($folderName) {
    $extras = @()
    if (Test-Path "$mcPath\$folderName") {
        $found = Get-ChildItem "$mcPath\$folderName" -Recurse -Include *.jar,*.zip,*.json
        foreach ($item in $found) {
            $relPath = $item.FullName.Substring(($mcPath).Length + 1).Replace("\", "/")
            if ($serverFiles -notcontains $relPath) {
                $extras += $relPath
            }
        }
    }
    return $extras
}

$extraMods = Get-Extras "mods"
$extraRes = Get-Extras "resourcepacks"
$extraShaders = Get-Extras "shaderpacks"

# ==============================================================================
# PHASE 2: THE REPORT
# ==============================================================================

Clear-Host
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "                 UPDATE SUMMARY REPORT                      " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
echo ""

# Report Java
if ($javaActionNeeded) { 
    Write-Host " [!] Java:      $javaStatus (Found: $currentJavaVerStr -> Need: $targetJavaVer)" -ForegroundColor Red 
} else { 
    Write-Host " [OK] Java:      $currentJavaVerStr" -ForegroundColor Green 
}

# Report Fabric
if ($fabricActionNeeded) { 
    Write-Host " [!] Fabric:    $fabricStatus (Found: $currentFabricVerStr -> Need: fabric-loader-$targetFabricVer-$targetMcVer)" -ForegroundColor Red 
} else { 
    Write-Host " [OK] Fabric:    $currentFabricVerStr" -ForegroundColor Green 
}

# Report Missing Files
if ($missingFiles.Count -gt 0) {
    Write-Host "`n [!] MISSING FILES ($($missingFiles.Count)): " -ForegroundColor Yellow
    foreach ($f in $missingFiles) { Write-Host "     + $f" -ForegroundColor Gray }
} else {
    Write-Host "`n [OK] Files:     No missing server files." -ForegroundColor Green
}

# Report Extras (The important part!)
$totalExtras = $extraMods.Count + $extraRes.Count + $extraShaders.Count
if ($totalExtras -gt 0) {
    Write-Host "`n [?] EXTRA FILES DETECTED (Not on server list):" -ForegroundColor Magenta
    
    if ($extraMods.Count -gt 0) {
        Write-Host "     Mods ($($extraMods.Count)):" -ForegroundColor Magenta
        foreach ($f in $extraMods) { Write-Host "       - $f" -ForegroundColor DarkGray }
    }
    if ($extraRes.Count -gt 0) {
        Write-Host "     Resource Packs ($($extraRes.Count)):" -ForegroundColor Magenta
        foreach ($f in $extraRes) { Write-Host "       - $f" -ForegroundColor DarkGray }
    }
    if ($extraShaders.Count -gt 0) {
        Write-Host "     Shaders ($($extraShaders.Count)):" -ForegroundColor Magenta
        foreach ($f in $extraShaders) { Write-Host "       - $f" -ForegroundColor DarkGray }
    }
}

Write-Host "============================================================" -ForegroundColor Cyan
echo ""

# ==============================================================================
# PHASE 3: INTERACTIVE DECISIONS
# ==============================================================================

# --- STEP 1: CRITICAL UPDATES (Java/Fabric) ---
if ($javaActionNeeded) {
    $c = Read-Host " > Update Java now? (Y/N)"
    if ($c -eq 'Y') {
        Write-Host "Opening Java Download..." -ForegroundColor Yellow
        Start-Process $javaLink
        Write-Host "Please install Java and run this script again."
        Read-Host "Press Enter to exit..."
        Exit
    }
}

if ($fabricActionNeeded) {
    $c = Read-Host " > Update Fabric Loader now? (Y/N)"
    if ($c -eq 'Y') {
        Write-Host "Downloading Fabric Installer..." -ForegroundColor Yellow
        $instPath = "$env:TEMP\Fabric_installer.jar"
        Invoke-WebRequest -Uri "$repoRawUrl/Fabric_installer.jar" -OutFile $instPath
        Write-Host "Installing Fabric $targetFabricVer for Minecraft $targetMcVer..." -ForegroundColor Cyan
        Start-Process -FilePath "java" -ArgumentList "-jar `"$instPath`" client -dir `"$mcPath`" -mcversion $targetMcVer -loader $targetFabricVer" -Wait -NoNewWindow
    }
}

# --- STEP 2: DOWNLOAD MISSING FILES ---
if ($missingFiles.Count -gt 0) {
    $c = Read-Host " > Download $($missingFiles.Count) missing server files? (Y/N)"
    if ($c -eq 'Y') {
        $failedFiles = @()
        Write-Host "   Some files are large (up to 100 MB). Please wait until it is done." -ForegroundColor Gray
        foreach ($file in $missingFiles) {
            $url = "$repoRawUrl/$($file.Replace(' ', '%20'))"
            if ($official.ContainsKey($file)) { $url = $official[$file].Url }
            $dest = "$mcPath\$($file.Replace('/', '\'))"
            
            $parent = Split-Path $dest -Parent
            if (-not (Test-Path $parent)) { New-Item -Path $parent -ItemType Directory | Out-Null }
            
            Write-Host "   Downloading: $file" -ForegroundColor Gray
            try {
                Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
                if ($official.ContainsKey($file) -and (Get-FileHash $dest -Algorithm SHA1).Hash -ne $official[$file].Sha1) { throw "wrong file" }
            } catch {
                # A half or wrong file would stop the game from starting, and would not be downloaded again.
                if (Test-Path $dest) { Remove-Item $dest -Force }
                $failedFiles += $file
                Write-Host "   [ERROR] Failed: $file" -ForegroundColor Red
            }
        }
        if ($failedFiles.Count -gt 0) {
            Write-Host "`n [!] $($failedFiles.Count) file(s) could not be downloaded. Run this installer again before you play." -ForegroundColor Red
        }
    }
}

# --- STEP 3: HANDLE EXTRAS (Granular Control) ---

# 3a. Mods
if ($extraMods.Count -gt 0) {
    Write-Host "`n > Found $($extraMods.Count) extra MODS." -ForegroundColor Magenta
    $c = Read-Host "   Delete them to match server? (Y = Delete / N = Keep)"
    if ($c -eq 'Y') {
        foreach ($file in $extraMods) {
            Remove-Item "$mcPath\$($file.Replace('/', '\'))" -Force
            Write-Host "   Deleted: $file" -ForegroundColor Red
        }
    } else {
        Write-Host "   Skipped. Keeping extra mods." -ForegroundColor Green
    }
}

# 3b. Resource Packs
if ($extraRes.Count -gt 0) {
    Write-Host "`n > Found $($extraRes.Count) extra RESOURCE PACKS." -ForegroundColor Magenta
    $c = Read-Host "   Delete them? (Y = Delete / N = Keep)"
    if ($c -eq 'Y') {
        foreach ($file in $extraRes) {
            Remove-Item "$mcPath\$($file.Replace('/', '\'))" -Force
            Write-Host "   Deleted: $file" -ForegroundColor Red
        }
    }
}

# 3c. Shader Packs
if ($extraShaders.Count -gt 0) {
    Write-Host "`n > Found $($extraShaders.Count) extra SHADERS." -ForegroundColor Magenta
    $c = Read-Host "   Delete them? (Y = Delete / N = Keep)"
    if ($c -eq 'Y') {
        foreach ($file in $extraShaders) {
            Remove-Item "$mcPath\$($file.Replace('/', '\'))" -Force
            Write-Host "   Deleted: $file" -ForegroundColor Red
        }
    }
}

# --- STEP 3d: SERVER SETTINGS ---
# settings.zip holds the settings of the mods, plus options.txt (controls, video). Each file is applied once,
# and again only when the pack gets a new version of it, so changes made in the game are kept.
$settingsMark = "$mcPath\config\server-pack-settings.txt"
# Lines of options.txt that stay the player's own if they already have the file.
$personal = @("soundCategory_*", "soundDevice", "directionalAudio", "showSubtitles", "mouseSensitivity", "mouseWheelSensitivity",
    "invert*Mouse", "discrete_mouse_scroll", "lang", "forceUnicodeFont", "mainHand", "modelPart_*", "narrator*", "highContrast*",
    "hideLightningFlashes", "darknessEffectScale", "screenEffectScale", "damageTiltStrength", "fullscreen", "exclusiveFullscreen",
    "overrideWidth", "overrideHeight", "preferredGraphicsBackend", "lastServer", "tutorialStep", "onboardAccessibility",
    "joinedFirstServer", "skipMultiplayerWarning", "telemetryOptInExtra", "sharePresence", "allowServerListing",
    "hideServerAddress", "onlyShowSecureChat", "chatVisibility", "realmsNotifications", "startedCleanly",
    "resourcePacks", "incompatibleResourcePacks")

function Merge-Options($srcPath, $destPath) {
    $mine = [ordered]@{}
    foreach ($l in [System.IO.File]::ReadAllLines($destPath)) { $i = $l.IndexOf(":"); if ($i -gt 0) { $mine[$l.Substring(0, $i)] = $l.Substring($i + 1) } }
    foreach ($l in [System.IO.File]::ReadAllLines($srcPath)) {
        $i = $l.IndexOf(":"); if ($i -le 0) { continue }
        $k = $l.Substring(0, $i); $v = $l.Substring($i + 1)
        if ($mine.Contains($k)) {
            if ($personal | Where-Object { $k -like $_ }) { continue }
            if ($k -eq "version" -and [int]$mine[$k] -gt [int]$v) { continue }
        }
        $mine[$k] = $v
    }
    $lines = [string[]]@($mine.Keys | ForEach-Object { "$($_):$($mine[$_])" })
    [System.IO.File]::WriteAllLines($destPath, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

$setDir = "$env:TEMP\server-pack-settings-$PID"
try {
    if (Test-Path $setDir) { Remove-Item $setDir -Recurse -Force }
    New-Item -Path $setDir -ItemType Directory | Out-Null
    Invoke-WebRequest -Uri "$repoRawUrl/settings.zip?t=$(Get-Date -UFormat %s)" -OutFile "$setDir\settings.zip" -UseBasicParsing
    Expand-Archive "$setDir\settings.zip" "$setDir\files" -Force
    $setRoot = (Resolve-Path "$setDir\files").ProviderPath
    if (-not (Test-Path -LiteralPath "$setRoot\options.txt")) { throw "settings.zip is incomplete" }

    $applied = @{}
    if (Test-Path $settingsMark) {
        foreach ($l in [System.IO.File]::ReadAllLines($settingsMark)) { $p = $l.Split(" ", 2); if ($p.Count -eq 2) { $applied[$p[1]] = $p[0] } }
    }
    $todo = @()
    foreach ($f in Get-ChildItem $setRoot -Recurse -File) {
        # Get-Item gives the long form of the path; TEMP can be a short one (JOHNDO~1).
        $rel = $f.FullName.Substring((Get-Item -LiteralPath $setRoot).FullName.Length + 1).Replace("\", "/")
        $hash = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA1).Hash
        $dest = "$mcPath\$($rel.Replace('/', '\'))"
        if ((Test-Path -LiteralPath $dest) -and $applied[$rel] -eq $hash) { continue }
        # The shader is only chosen for a player at the first install. After that it is their own choice.
        if ($rel -eq "config/iris.properties" -and (Test-Path -LiteralPath $dest) -and $applied.ContainsKey($rel)) { continue }
        $todo += [pscustomobject]@{ Rel = $rel; Hash = $hash; Src = $f.FullName; Dest = $dest }
    }
    if ($todo.Count -eq 0) {
        Write-Host "`n [OK] Settings:  Already set up. Your own changes are kept." -ForegroundColor Green
    } else {
        Write-Host "`n > The server has $($todo.Count) new settings files (mods, controls, video, camera)." -ForegroundColor Magenta
        Write-Host "   Your volume, mouse speed and language stay. Your current settings are backed up first." -ForegroundColor Gray
        $c = Read-Host "   Use the server's settings? (Y/N)"
        if ($c -eq 'Y') {
            # The game writes its settings when it closes, which would undo this.
            while (Get-Process -Name java, javaw -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like "Minecraft*" }) {
                Write-Host "`n [!] Minecraft is open. Close it so the settings can be changed." -ForegroundColor Yellow
                Read-Host "   Press Enter once Minecraft is closed"
            }
            $backup = "$mcPath\settings-backup-$(Get-Date -Format 'yyyy-MM-dd_HH-mm-ss')"
            $backedUp = $false; $failedSet = 0
            foreach ($t in $todo) {
                try {
                    New-Item -Path (Split-Path $t.Dest -Parent) -ItemType Directory -Force -ErrorAction Stop | Out-Null
                    $had = Test-Path -LiteralPath $t.Dest
                    if ($had) {
                        $b = "$backup\$($t.Rel.Replace('/', '\'))"
                        New-Item -Path (Split-Path $b -Parent) -ItemType Directory -Force -ErrorAction Stop | Out-Null
                        Copy-Item -LiteralPath $t.Dest $b -ErrorAction Stop
                        $backedUp = $true
                    }
                    if ($had -and $t.Rel -eq "options.txt") { Merge-Options $t.Src $t.Dest }
                    else { Copy-Item -LiteralPath $t.Src $t.Dest -Force -ErrorAction Stop }
                    # Fewer background threads for distant terrain on smaller processors.
                    if ($t.Rel -eq "config/voxy-config.json" -and [Environment]::ProcessorCount -lt 12) {
                        $n = [Math]::Max(1, [int][Math]::Floor([Environment]::ProcessorCount / 2))
                        $txt = [System.IO.File]::ReadAllText($t.Dest) -replace '"service_threads": *\d+', "`"service_threads`": $n"
                        [System.IO.File]::WriteAllText($t.Dest, $txt)
                    }
                    $applied[$t.Rel] = $t.Hash
                } catch {
                    $failedSet++
                    Write-Host "   [ERROR] Could not set: $($t.Rel)" -ForegroundColor Red
                }
            }
            [System.IO.File]::WriteAllLines($settingsMark, [string[]]@($applied.Keys | Sort-Object | ForEach-Object { "$($applied[$_]) $_" }))
            Write-Host "`n [OK] $($todo.Count - $failedSet) settings files set." -ForegroundColor Green
            if ($backedUp) { Write-Host "     Your old ones are in: $backup" -ForegroundColor Gray }
        } else {
            Write-Host "   Skipped. Keeping your own settings." -ForegroundColor Green
        }
    }
} catch {
    Write-Host "`n [!] Could not get the server's settings; yours were left as they are. Run this installer again later." -ForegroundColor Yellow
}
if (Test-Path $setDir) { Remove-Item $setDir -Recurse -Force -ErrorAction SilentlyContinue }

# --- STEP 4: ENABLE SERVER RESOURCE PACKS (in the right order) ---
# ResourcePackOrder.txt lists packs highest priority first; options.txt stores them lowest first.
function Get-PackList($optLines, $key) {
    $line = $optLines | Where-Object { $_ -like "$($key):*" } | Select-Object -First 1
    if (-not $line) { return @() }
    $vals = @()
    foreach ($m in [regex]::Matches($line.Substring($key.Length + 1), '"((?:[^"\\]|\\.)*)"')) {
        $vals += [regex]::Unescape($m.Groups[1].Value)
    }
    return $vals
}
function ConvertTo-PackJson($arr) {
    '[' + (($arr | ForEach-Object { '"' + ($_.Replace('\', '\\').Replace('"', '\"')) + '"' }) -join ',') + ']'
}

$packOrder = @()
$modPacks = @()
$oldPacks = @()
$droppedPacks = @()
try {
    $orderRaw = (Invoke-WebRequest -Uri "$repoRawUrl/ResourcePackOrder.txt?t=$(Get-Date -UFormat %s)" -UseBasicParsing).Content
    $packOrder = @($orderRaw -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" -and -not $_.StartsWith("#") })
    $oldPacks = @($orderRaw -split "`n" | Where-Object { $_ -like "# Older Minecraft:*" } | ForEach-Object { $_.Split(":", 2)[1].Trim() })
    # "# From a mod: continuity:default" is a pack inside a mod; the name before the colon is the mod.
    $modPacks = @($orderRaw -split "`n" | Where-Object { $_ -like "# From a mod:*" } | ForEach-Object { $_.Split(":", 2)[1].Trim() })
    $droppedPacks = @($orderRaw -split "`n" | Where-Object { $_ -like "# Dropped:*" } | ForEach-Object { "file/" + $_.Split(":", 2)[1].Trim() })
} catch {
    Write-Host "`n [!] Could not fetch the resource pack order; skipping." -ForegroundColor Yellow
}

if ($packOrder.Count -gt 0) {
    # Only the game itself (java/javaw) rewrites options.txt on exit; the launcher is fine to leave open.
    $mcOpen = Get-Process -Name java, javaw -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like "Minecraft*" }
    if ($mcOpen) {
        Write-Host "`n [!] Minecraft is open. Close it so the resource packs can be enabled." -ForegroundColor Yellow
        Read-Host "   Press Enter once Minecraft is closed"
    }

    $ours = @($modPacks | Where-Object { Test-Path "$mcPath\mods\$($_.Split(':')[0])-*.jar" })
    for ($i = $packOrder.Count - 1; $i -ge 0; $i--) {
        if (Test-Path "$mcPath\resourcepacks\$($packOrder[$i])") { $ours += "file/$($packOrder[$i])" }
    }

    $optionsPath = "$mcPath\options.txt"
    $optLines = @()
    if (Test-Path $optionsPath) { $optLines = [System.IO.File]::ReadAllLines($optionsPath) }

    # A pack the server dropped is switched off; the file stays unless the player deletes it.
    $current = @(Get-PackList $optLines "resourcePacks" | Where-Object { $droppedPacks -notcontains $_ })
    if ($current.Count -eq 0) { $current = @("vanilla", "fabric") }
    if ((@($current | Where-Object { $ours -contains $_ }) -join "|") -eq ($ours -join "|")) {
        # All on and in the right order already: leave the list as it is.
        $newPacks = $current
    } else {
        # Morph Quest's wording pack has to stay above the others.
        $top = @($current | Where-Object { $_ -eq "morphquest:wording" })
        $newPacks = @($current | Where-Object { $ours -notcontains $_ -and $top -notcontains $_ }) + $ours + $top
    }
    # A pack made for an older Minecraft stays off unless it is in this list. A pack that does fit must NOT be in it:
    # the game would then only take it off the list and leave the pack off until the next start.
    $newIncompat = @(Get-PackList $optLines "incompatibleResourcePacks" | Where-Object { $ours -notcontains $_ }) + @($ours | Where-Object { $oldPacks -contains ($_ -replace '^file/', '') })

    $rpLine = "resourcePacks:" + (ConvertTo-PackJson $newPacks)
    $icLine = "incompatibleResourcePacks:" + (ConvertTo-PackJson $newIncompat)
    $out = New-Object System.Collections.Generic.List[string]
    $doneRp = $false; $doneIc = $false
    foreach ($l in $optLines) {
        if ($l -like "resourcePacks:*") { $out.Add($rpLine); $doneRp = $true }
        elseif ($l -like "incompatibleResourcePacks:*") { $out.Add($icLine); $doneIc = $true }
        else { $out.Add($l) }
    }
    if (-not $doneRp) { $out.Add($rpLine) }
    if (-not $doneIc) { $out.Add($icLine) }
    [System.IO.File]::WriteAllLines($optionsPath, $out, (New-Object System.Text.UTF8Encoding($false)))

    Write-Host "`n [OK] Resource packs enabled (top = highest priority):" -ForegroundColor Green
    for ($i = $ours.Count - 1; $i -ge 0; $i--) { Write-Host "     $($ours[$i] -replace '^file/', '')" -ForegroundColor Gray }
}

# --- STEP 5: ADD THE SERVER TO THE MULTIPLAYER LIST AND SHOW ITS ADDRESS ---
# ServerInfo.txt in the repo holds "Name:" and "Address:", so the address can change without a new installer.
function Get-NbtString([string]$s) {
    $b = [System.Text.Encoding]::UTF8.GetBytes($s)
    return [byte[]](@([byte](($b.Length -shr 8) -band 0xFF), [byte]($b.Length -band 0xFF)) + $b)
}
function Add-ServerEntry($datPath, $name, $addr) {
    # servers.dat is uncompressed NBT: a root compound holding the list "servers" of {name, ip} compounds.
    $entry = [byte[]](@(8) + (Get-NbtString "name") + (Get-NbtString $name) + @(8) + (Get-NbtString "ip") + (Get-NbtString $addr) + @(0))
    $header = [byte[]](@(0x0A, 0, 0, 0x09) + (Get-NbtString "servers"))
    if (-not (Test-Path $datPath)) {
        [System.IO.File]::WriteAllBytes($datPath, [byte[]]($header + @(0x0A, 0, 0, 0, 1) + $entry + @(0)))
        return "added"
    }
    $data = [System.IO.File]::ReadAllBytes($datPath)
    if ([System.Text.Encoding]::UTF8.GetString($data).Contains($addr)) { return "present" }
    $h = $header.Length
    if ($data.Length -lt $h + 6) { return "unknown" }
    for ($i = 0; $i -lt $h; $i++) { if ($data[$i] -ne $header[$i]) { return "unknown" } }
    $type = $data[$h]
    $count = ([int]$data[$h + 1] -shl 24) -bor ([int]$data[$h + 2] -shl 16) -bor ([int]$data[$h + 3] -shl 8) -bor [int]$data[$h + 4]
    if ($type -ne 0x0A -and -not ($type -eq 0 -and $count -eq 0)) { return "unknown" }
    $count++
    $new = New-Object System.Collections.Generic.List[byte]
    $new.AddRange([byte[]]$data[0..($h - 1)])
    $new.Add(0x0A)
    $new.AddRange([byte[]]@([byte](($count -shr 24) -band 0xFF), [byte](($count -shr 16) -band 0xFF), [byte](($count -shr 8) -band 0xFF), [byte]($count -band 0xFF)))
    $new.AddRange($entry)
    $new.AddRange([byte[]]$data[($h + 5)..($data.Length - 1)])
    Copy-Item $datPath "$datPath.bak" -Force
    [System.IO.File]::WriteAllBytes($datPath, $new.ToArray())
    return "added"
}

$srvName = "Minecraft Server"; $srvAddr = ""
try {
    $infoRaw = (Invoke-WebRequest -Uri "$repoRawUrl/ServerInfo.txt?t=$(Get-Date -UFormat %s)" -UseBasicParsing).Content
    foreach ($l in ($infoRaw -split "`n")) {
        $l = $l.Trim()
        if ($l -like "Name:*") { $srvName = $l.Substring(5).Trim() }
        elseif ($l -like "Address:*") { $srvAddr = $l.Substring(8).Trim() }
    }
} catch { }

if ($srvAddr -ne "") {
    # Minecraft rewrites servers.dat while it runs, so it must be closed first.
    $mcOpen = Get-Process -Name java, javaw -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like "Minecraft*" }
    if ($mcOpen) {
        Write-Host "`n [!] Minecraft is open. Close it so the server can be added to your list." -ForegroundColor Yellow
        Read-Host "   Press Enter once Minecraft is closed"
    }
    $result = "unknown"
    try { $result = Add-ServerEntry "$mcPath\servers.dat" $srvName $srvAddr } catch { $result = "unknown" }
    if ($result -eq "added") { Write-Host "`n [OK] '$srvName' added to the top of your Multiplayer server list." -ForegroundColor Green }
    elseif ($result -eq "present") { Write-Host "`n [OK] The server is already in your Multiplayer list." -ForegroundColor Green }
    else { Write-Host "`n [!] Couldn't add the server to your list automatically; add it by hand with the address below." -ForegroundColor Yellow }

    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "  SERVER ADDRESS:  $srvAddr" -ForegroundColor White
    Write-Host "  Play with the fabric-loader-0.20.1-26.3 profile." -ForegroundColor Gray
    Write-Host "============================================================" -ForegroundColor Cyan
}

echo ""
Write-Host "------------------------------------------------------------" -ForegroundColor Green
Write-Host " PROCESS COMPLETE. " -ForegroundColor Green
Write-Host "------------------------------------------------------------" -ForegroundColor Green
Read-Host "Press Enter to finish..."