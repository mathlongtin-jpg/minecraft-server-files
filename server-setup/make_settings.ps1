# Packs the pack owner's Minecraft settings into settings.zip, which the installer gives to players.
# Run it on the PC whose settings should be used, with Minecraft closed, then commit settings.zip.
param([string]$mc = "$env:APPDATA\.minecraft", [string]$out = "$PSScriptRoot\..\settings.zip")
$ErrorActionPreference = "Stop"

# Left out: settings of mods that are not in the pack, voice chat data (names of other players),
# identifiers of this PC, "already done" markers and generated documentation.
$skip = @(
    "BBEConfig.json", "autofish.config", "boatiview/*", "elytra*", "cardinal-components-api.properties", "chunky/*",
    "configured-client.properties", "do_a_barrel_roll-*", "firstperson.json", "inventory_*", "justzoom/*",
    "legacy-freecam.json5", "libjf-*", "locomotion.json", "mapdistancefix.json", "mas_config.json5",
    "moreculling.toml", "notenoughanimations.json", "purescale.json", "resource_backpacks/*", "respackopts/*",
    "rustling_leaves-client.toml", "requiredmods.json", "transition.json", "trender.json", "twod_projectiles.json5",
    "visual-snowy-leaves.json", "voicechat/*", "waystones-common.toml", "xaero*",
    "sodium-fingerprint.json", "morphquest-*-set.txt", "questwheel-*-set.txt", "server-pack-settings.txt",
    "punchy/triggerable-keybindings.json",
    "streamsreflowing/bank_*", "*.bak"
)
$work = Join-Path $env:TEMP ("pack-settings-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory "$work\config" | Out-Null
$root = (Resolve-Path "$mc\config").Path
$names = @()
foreach ($f in Get-ChildItem $root -Recurse -File) {
    $rel = $f.FullName.Substring($root.Length + 1).Replace("\", "/")
    if ($skip | Where-Object { $rel -like $_ }) { continue }
    $dest = "$work\config\" + $rel.Replace("/", "\")
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item $f.FullName $dest
    $names += "config/$rel"
}
# punchy_moves/tutorial_seen_v1 is packed on purpose: it keeps Punchy's welcome window away from new players.
if (-not (Test-Path "$work\config\punchy_moves\tutorial_seen_v1")) { throw "punchy_moves/tutorial_seen_v1 is missing: new players would get Punchy's welcome window" }
# New players start over the shoulder, even if the pack owner last played in first person.
$ss = "$work\config\shouldersurfing-client.toml"
[System.IO.File]::WriteAllText($ss, ([System.IO.File]::ReadAllText($ss) -replace 'default_perspective = "\w+"', 'default_perspective = "SHOULDER_SURFING"'))
# New players start with this shader, whatever the pack owner uses.
$ir = "$work\config\iris.properties"
[System.IO.File]::WriteAllText($ir, ([System.IO.File]::ReadAllText($ir) -replace '(?m)^shaderPack=[^\r\n]*', 'shaderPack=ComplementaryReimagined_r5.10.1.zip' -replace '(?m)^enableShaders=[^\r\n]*', 'enableShaders=true'))
# The quest wheel is drawn flat: Spatial GUI would move it away from the middle of the screen.
$sg = [System.IO.File]::ReadAllText("$work\config\spatial-gui.json5")
if ($sg -notmatch 'questwheel\.client\.WheelScreen"\s*[,\]]') { [System.IO.File]::WriteAllText("$work\config\spatial-gui.json5", ($sg -replace 'disabledScreens: \[', "disabledScreens: [`n`t`t`"questwheel.client.WheelScreen`",")) }
# Jacaranda (weapon auras) is drawn flat too, and always gets the server's own settings, so that everybody sees the same effects.
$sg = [System.IO.File]::ReadAllText("$work\config\spatial-gui.json5")
if ($sg -notmatch 'JacarandaScreen"\s*[,\]]') { [System.IO.File]::WriteAllText("$work\config\spatial-gui.json5", ($sg -replace 'disabledScreens: \[', "disabledScreens: [`n`t`t`"dev.jacaranda.mc.ui.JacarandaScreen`",")) }
# The voice chat menus are drawn flat: tilted, their text runs off the screen. List: server-setup\flat-voice-screens.txt.
$sg = [System.IO.File]::ReadAllText("$work\config\spatial-gui.json5")
foreach ($v in (Get-Content "$PSScriptRoot\flat-voice-screens.txt" | Where-Object { $_ -and -not $sg.Contains("`"$_`"") })) { $sg = $sg -replace 'disabledScreens: \[', "disabledScreens: [`n`t`t`"$v`"," }
[System.IO.File]::WriteAllText("$work\config\spatial-gui.json5", $sg)
New-Item -ItemType Directory -Force "$work\config\jacaranda" | Out-Null
Copy-Item "$PSScriptRoot\jacaranda.json" "$work\config\jacaranda\jacaranda.json" -Force
if ($names -notcontains "config/jacaranda/jacaranda.json") { $names += "config/jacaranda/jacaranda.json" }
# Better Horses: always the server's own file, so that no extra meters or perks show up at the players.
Copy-Item "$PSScriptRoot\icys-better-horses.json" "$work\config\icys-better-horses.json" -Force
if ($names -notcontains "config/icys-better-horses.json") { $names += "config/icys-better-horses.json" }
# The keys are left out: players get the default ones, and Quest Wheel settles the clashes at the first start.
# The last server played is nobody's business.
$opt = [System.IO.File]::ReadAllLines("$mc\options.txt") | Where-Object { $_ -notlike "key_*" } | ForEach-Object {
    if ($_ -like "lastServer:*") { "lastServer:" }
    else { $_ }
}
[System.IO.File]::WriteAllLines("$work\options.txt", [string[]]$opt, (New-Object System.Text.UTF8Encoding($false)))
$names += "options.txt"

if (Test-Path $out) { Remove-Item $out }
Compress-Archive -Path "$work\*" -DestinationPath $out
# This PC is where these settings come from, so the installer must not put them back over newer changes here.
$mark = $names | ForEach-Object { (Get-FileHash ("$work\" + $_.Replace("/", "\")) -Algorithm SHA1).Hash + " " + $_ }
[System.IO.File]::WriteAllLines("$mc\config\server-pack-settings.txt", [string[]]$mark)
Remove-Item $work -Recurse -Force
Write-Host "$($names.Count) settings files packed."
$names
