# Installs Whisperstone, or updates it: the add-on into the game, then the program
# (program.ps1). It has to run on the desktop the game is on, to see the screen.
# Needs both programs in companion\ built (README.md) and the game closed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
if (Get-Process Wow -ErrorAction SilentlyContinue) { throw 'Quit World of Warcraft first.' }

& (Join-Path $repo 'companion\whisperstone.exe') install (Join-Path $repo 'addon\Whisperstone')
if ($LASTEXITCODE) { throw 'The add-on was not installed.' }
& (Join-Path $PSScriptRoot 'program.ps1')
Write-Output 'Installed. In the game: /ws start, then /ws pair for the phone.'
