# Puts the stage 1 add-on, its empty letters and its silent bells into the game's
# add-on folder. Run it with the game closed: the game only finds new files at launch.
param([string]$AddOns, [string]$TestDir)
. (Join-Path $PSScriptRoot 'common.ps1')
if (-not $AddOns) { $AddOns = $DefaultAddOns }

if (-not $TestDir -and (Get-Game)) { Write-Host 'Quit World of Warcraft first, then run this again.'; exit 1 }
if (-not (Test-Path -LiteralPath $AddOns)) { Write-Host "No add-on folder at $AddOns"; exit 1 }

$source = Join-Path $PSScriptRoot '..\..\addon\Whisperstone'
$root = Join-Path $AddOns 'Whisperstone'
[void](New-Item -ItemType Directory -Force -Path $root)
Get-ChildItem -LiteralPath $source -File | Copy-Item -Destination $root -Force
Restore-Bells $root

1..$LetterCount | ForEach-Object {
    $name = 'Whisperstone_L{0:d2}' -f $_
    $folder = Join-Path $AddOns $name
    [void](New-Item -ItemType Directory -Force -Path $folder)
    Write-Text (Join-Path $folder "$name.toc") (@(
        '## Interface: 16001', "## Title: Whisperstone letter $_", '## LoadOnDemand: 1',
        '## Dependencies: Whisperstone', '', 'Letter.lua', '') -join "`n")
    Write-Text (Join-Path $folder 'Letter.lua') "Whisperstone_Letter = nil`n"
}
Write-Host "Installed Whisperstone and $LetterCount letters in $AddOns"
Write-Host 'Next: start the game, then run probe.ps1.'
