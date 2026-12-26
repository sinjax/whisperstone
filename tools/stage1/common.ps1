# Shared by install.ps1, probe.ps1 and uninstall.ps1.
$ErrorActionPreference = 'Stop'
$LetterCount = 40
$DefaultAddOns = 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns'

function Get-Game {
    # Retail's program is also called Wow.exe, so look at the folder too.
    Get-Process Wow -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and (Split-Path -Leaf (Split-Path -Parent $_.Path)) -eq '_forever_' } |
        Select-Object -First 1
}

function Get-OurFolders([string]$AddOns) {
    @('Whisperstone') + (1..$LetterCount | ForEach-Object { 'Whisperstone_L{0:d2}' -f $_ }) |
        ForEach-Object { Join-Path $AddOns $_ }
}

function Write-Text([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

function Write-Silence([string]$Path) {
    # A hundredth of a second of 8-bit silence.
    $wav = New-Object byte[] 124
    [Text.Encoding]::ASCII.GetBytes('RIFF').CopyTo($wav, 0)
    [BitConverter]::GetBytes(116).CopyTo($wav, 4)
    [Text.Encoding]::ASCII.GetBytes('WAVEfmt ').CopyTo($wav, 8)
    [BitConverter]::GetBytes(16).CopyTo($wav, 16)
    [BitConverter]::GetBytes([int16]1).CopyTo($wav, 20)
    [BitConverter]::GetBytes([int16]1).CopyTo($wav, 22)
    [BitConverter]::GetBytes(8000).CopyTo($wav, 24)
    [BitConverter]::GetBytes(8000).CopyTo($wav, 28)
    [BitConverter]::GetBytes([int16]1).CopyTo($wav, 32)
    [BitConverter]::GetBytes([int16]8).CopyTo($wav, 34)
    [Text.Encoding]::ASCII.GetBytes('data').CopyTo($wav, 36)
    [BitConverter]::GetBytes(80).CopyTo($wav, 40)
    for ($i = 44; $i -lt 124; $i++) { $wav[$i] = 128 }
    [IO.File]::WriteAllBytes($Path, $wav)
}

# The bells and the self-test sounds, all on disk, as the game must find them at launch.
function Restore-Bells([string]$Root) {
    foreach ($kind in 'bells', 'ctl') {
        foreach ($folder in "$kind.parked", $kind) {
            $path = Join-Path $Root $folder
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
        }
        [void](New-Item -ItemType Directory -Path (Join-Path $Root $kind))
    }
    1..$LetterCount | ForEach-Object { Write-Silence (Join-Path $Root ('bells\{0:d3}.wav' -f $_)) }
    @('on') + (1..9 | ForEach-Object { "off$_" }) | ForEach-Object { Write-Silence (Join-Path $Root "ctl\$_.wav") }
}

# With the game up: every bell away, then one back to prove that bells can ring.
function Hide-Bells([string]$Root) {
    foreach ($kind in 'bells', 'ctl') {
        Move-Item -LiteralPath (Join-Path $Root $kind) -Destination (Join-Path $Root "$kind.parked")
        [void](New-Item -ItemType Directory -Path (Join-Path $Root $kind))
    }
    Write-Silence (Join-Path $Root 'ctl\on.wav')
}
