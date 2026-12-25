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
    "rustling_leaves-client.toml", "skinlayers.json", "transition.json", "trender.json", "twod_projectiles.json5",
    "visual-snowy-leaves.json", "voicechat/*", "waystones-common.toml", "xaero*",
    "sodium-fingerprint.json", "morphquest-*-set.txt", "punchy_moves/tutorial_seen_v1", "server-pack-settings.txt",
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
# V belongs to calling dragons, not to the Punchy Moves camera. The last server played is nobody's business.
$opt = [System.IO.File]::ReadAllLines("$mc\options.txt") | ForEach-Object {
    if ($_ -like "lastServer:*") { "lastServer:" }
    elseif ($_ -eq "key_key.punchy_moves.camera_toggle_v:key.keyboard.v") { "key_key.punchy_moves.camera_toggle_v:key.keyboard.unknown" }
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
