# Removes exactly the folders install.ps1 made. The scores the game saved for the
# add-on (WTF\...\SavedVariables\Whisperstone.lua) are left alone.
param([string]$AddOns, [string]$TestDir)
. (Join-Path $PSScriptRoot 'common.ps1')
if (-not $AddOns) { $AddOns = $DefaultAddOns }

if (-not $TestDir -and (Get-Game)) { Write-Host 'Quit World of Warcraft first, then run this again.'; exit 1 }
$gone = 0
foreach ($folder in Get-OurFolders $AddOns) {
    if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force; $gone++ }
}
Write-Host "Removed $gone Whisperstone folders from $AddOns"
