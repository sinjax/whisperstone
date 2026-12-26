# The PC half of the stage 1 tests. Run it in a normal window on the desktop, with the
# game open, and leave it running while you type /ws commands in the game.
#
#   probe.ps1            reads the blocks and writes letters. Never presses a key.
#   probe.ps1 -Keys      also allows tests 4b, 4c and 6, after you type yes.
#
# It captures one 800 by 48 pixel corner of the game window. It writes scores to
# %LOCALAPPDATA%\Whisperstone\stage1.jsonl: counts, times and yes/no, no chat.
# -TestDir is for test/stage1/test_stage1.py, which plays the part of the game.
param([switch]$Keys, [string]$AddOns, [string]$TestDir)
. (Join-Path $PSScriptRoot 'common.ps1')
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -Path (Join-Path $PSScriptRoot 'Native.cs') -ReferencedAssemblies System.Drawing
if (-not $AddOns) { $AddOns = $DefaultAddOns }

$root = Join-Path $AddOns 'Whisperstone'
if (-not (Test-Path -LiteralPath $root)) { Write-Host 'Run install.ps1 first.'; exit 1 }
$data = if ($TestDir) { $TestDir } else { Join-Path $env:LOCALAPPDATA 'Whisperstone' }
[void](New-Item -ItemType Directory -Force -Path $data)
$statePath = Join-Path $data 'stage1-state.json'
$logPath = Join-Path $data 'stage1.jsonl'
[void][Whisperstone.Game]::SetProcessDPIAware()

if ($Keys -and -not $TestDir) {
    Write-Host 'With -Keys this program presses keys in the game: one tap for test 4b, and'
    Write-Host 'paste and Enter for 4c and 6. Blizzard has not approved that. It only does so'
    Write-Host 'after you start one of those tests in the game, and only while the game is in front.'
    if ((Read-Host 'Type yes to allow it') -ne 'yes') { $Keys = $false; Write-Host 'No keys, then.' }
}

function Save-Score([hashtable]$Entry) {
    $Entry.at = (Get-Date).ToString('s')
    [IO.File]::AppendAllText($logPath, (ConvertTo-Json -Compress $Entry) + "`n")
}

# --- The game: its session, and what it is showing ------------------------------

function Get-Session {
    if ($TestDir) {
        $path = Join-Path $TestDir 'game.txt'
        if (Test-Path -LiteralPath $path) { return @{ id = [IO.File]::ReadAllText($path).Trim(); window = [IntPtr]::Zero } }
        return $null
    }
    $game = Get-Game
    if (-not $game) { return $null } # it can be running with no window for a moment
    @{ id = '{0}:{1}' -f $game.Id, $game.StartTime.Ticks; window = $game.MainWindowHandle }
}

# Returns the strip as an object, or nothing.
function Read-Strip {
    $image = $null
    if ($TestDir) {
        try {
            $stream = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes((Join-Path $TestDir 'frame.png')))
            $image = New-Object Drawing.Bitmap $stream
        } catch { return }
    } else { $image = [Whisperstone.Game]::Corner($session.window) }
    if (-not $image) { return }
    $text = [Whisperstone.Strip]::Decode($image)
    $image.Dispose()
    if (-not $text) { return }
    if ($text[0] -eq '!') { $script:damaged++; return }
    $lines = $text -split "`n"
    $head = $lines[0] -split '\|'
    if ($head[0] -ne 'W1' -or $head[1] -ne $state.token) { return }
    @{ boot = $head[2]; next = [int]$head[4]; flags = $head[5]; focus = [int]$head[6]; job = $head[7]
       records = @($lines | Select-Object -Skip 1) }
}

function Wait-Focus([int]$Wanted) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.ElapsedMilliseconds -lt 1000) {
        $strip = Read-Strip
        if ($strip -and $strip.focus -eq $Wanted) { return $true }
        Start-Sleep -Milliseconds 20
    }
    $false
}

# --- Letters --------------------------------------------------------------------

$letters = @{}
function Send-Letter([int]$n) {
    if ($n -gt $LetterCount) { Write-Host 'No letters left. Restart the game to refill them.'; return }
    $text = 'whisperstone letter {0} {1}' -f $n, ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $bytes = [Text.Encoding]::UTF8.GetBytes($text)
    $hex = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    $path = Join-Path $AddOns ('Whisperstone_L{0:d2}\Letter.lua' -f $n)
    Write-Text "$path.new" ('Whisperstone_Letter = {{ token = "{0}", n = {1}, hex = "{2}" }}' -f $state.token, $n, $hex)
    # Swapped in whole, so the game can't read half a letter.
    for ($try = 1; ; $try++) {
        try { [IO.File]::Replace("$path.new", $path, [NullString]::Value); break }
        catch { if ($try -ge 5) { throw }; Start-Sleep -Milliseconds (25 * $try) }
    }
    $letters[$n] = @{ sum = [Whisperstone.Strip]::Fletcher($bytes, 0, $bytes.Length); length = $bytes.Length
                      clock = [Diagnostics.Stopwatch]::StartNew() }
    Write-Silence (Join-Path $root ('bells\{0:d3}.wav' -f $n))
}

# --- Keys -----------------------------------------------------------------------

$CTRL = 0x11; $ALT = 0x12; $SHIFT = 0x10; $ENTER = 0x0D
function Send-Keys([int[]]$Codes) {
    if ($TestDir) { [IO.File]::AppendAllText((Join-Path $TestDir 'keys.txt'), ($Codes -join '+') + "`n"); return }
    if (-not [Whisperstone.Game]::Press($Codes)) { throw 'Windows refused the key press.' }
}
function Test-InFront { $TestDir -or [Whisperstone.Game]::InFront($session.window) }

# Why now is a bad moment, or nothing. Waits up to 2 s for keys to be let go.
function Get-Objection {
    if (-not $Keys) { return 'keys not allowed' }
    if (-not (Test-InFront)) { return 'game not in front' }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (-not $TestDir -and [Whisperstone.Game]::KeyHeld()) {
        if ($clock.ElapsedMilliseconds -gt 2000) { return 'key held' }
        Start-Sleep -Milliseconds 20
    }
    $strip = Read-Strip
    if (-not $strip) { return 'blocks not readable' }
    if ($strip.focus -ne 0) { return 'text box open' }
    if (-not (Test-InFront)) { return 'game not in front' }
}

function Send-Paste([string]$Text) {
    $before = $null
    if (-not $TestDir) {
        if ([Windows.Forms.Clipboard]::ContainsText()) { $before = [Windows.Forms.Clipboard]::GetText() }
        $item = New-Object Windows.Forms.DataObject
        $item.SetText($Text)
        # Keep it out of clipboard history and off other devices.
        foreach ($name in 'ExcludeClipboardContentFromMonitorProcessing', 'CanIncludeInClipboardHistory', 'CanUploadToCloudClipboard') {
            $item.SetData($name, (New-Object IO.MemoryStream (, (New-Object byte[] 4))))
        }
        [Windows.Forms.Clipboard]::SetDataObject($item, $true)
    } else { [IO.File]::WriteAllText((Join-Path $TestDir 'clipboard.txt'), $Text) }
    try {
        Send-Keys @($CTRL, $SHIFT, 0x7A) # F11, bound to the game's own "open chat"
        # Go on only once the game says its chat box, and nothing else, has the keyboard.
        if (-not (Wait-Focus 1)) { return 'stopped: chat box did not open' }
        if (-not (Test-InFront)) { return 'stopped: game not in front' }
        Send-Keys @($CTRL, 0x56)
        Start-Sleep -Milliseconds 100
        if (-not (Wait-Focus 1) -or -not (Test-InFront)) { return 'stopped: lost the chat box, text not sent' }
        Send-Keys @($ENTER)
        if (-not (Wait-Focus 0)) { return 'sent, but a text box is still open' }
        'typed'
    } finally {
        if (-not $TestDir -and [Windows.Forms.Clipboard]::GetText() -eq $Text) {
            if ($before) { [Windows.Forms.Clipboard]::SetText($before) } else { [Windows.Forms.Clipboard]::Clear() }
        }
    }
}

# --- Jobs and records -----------------------------------------------------------

function Invoke-Job($strip) {
    $test, $rest = $strip.job -split ':'
    $k = ($rest -split '\.')[0]
    if ($test -eq '2' -or $test -eq '3') { Send-Letter $strip.next; return }
    if ($test -ne '4b' -and $test -ne '4c' -and $test -ne '6') { return }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $result = Get-Objection
    if ($result) { $result = "refused: $result" }
    elseif ($test -eq '4b') { Send-Keys @($CTRL, $ALT, $SHIFT, 0x7B); $result = 'tapped' } # F12
    else { $result = Send-Paste "/s whisperstone test $test $k" }
    Write-Host "  $test #$k $result"
    Save-Score @{ test = $test; n = [int]$k; pc = $result; ms = $clock.ElapsedMilliseconds }
}

function Read-Record([string]$Line) {
    $f = $Line -split '\|'
    switch -CaseSensitive ($f[1]) {
        'S' { Write-Host "Connected to the game (interface $($f[3]), $($f[2]))."; Save-Score @{ connected = $f[2]; interface = $f[3] } }
        'G' {
            $letter = $letters[[int]$f[2]]
            if ($letter) {
                $right = [int]$f[3] -eq $letter.length -and [int]$f[4] -eq $letter.sum
                $ms = $letter.clock.ElapsedMilliseconds
                Write-Host "  letter $($f[2]): $(if ($right) { 'correct' } else { 'WRONG TEXT' }), $ms ms"
                Save-Score @{ letter = [int]$f[2]; correct = $right; ms = $ms }
            }
        }
        'X' { Write-Host "  letter $($f[3]) failed: $($f[4])"; Save-Score @{ letter = [int]$f[3]; error = $f[4] } }
        'R' {
            Write-Host "  test $($f[2]) $($f[3]) #$($f[4]): $($f[5])$(if ($f[8] -ne '0') { " (display flipped $($f[8]) times)" })"
            Save-Score @{ test = $f[2]; mode = $f[3]; n = [int]$f[4]; game = $f[5]; combat = $f[6] -eq 'C'
                          lockdown = $f[7] -eq 'L'; flips = [int]$f[8]; detail = $f[9] }
        }
        'L' { Write-Host "  chat is $($f[3]) here: $($f[2])"; Save-Score @{ place = $f[2]; chat = $f[3] } }
        'F' { $script:filler++ }
        'E' {
            if ($f[2] -eq '5' -and [int]$f[3] -gt 0) {
                $total = [int]$f[3]
                $percent = [Math]::Floor(100000 * $filler / $total) / 1000
                Write-Host "Test 5: $filler of $total lines read ($percent %), $lost records missed, $damaged damaged frames ignored."
                Save-Score @{ test = '5'; read = $filler; total = $total; missed = $lost; damaged = $damaged }
                $script:filler = 0
            } else { Write-Host "Test $($f[2]) finished." }
        }
    }
}

# --- Main -----------------------------------------------------------------------

$state = @{ session = ''; token = '' }
if (Test-Path -LiteralPath $statePath) {
    $saved = [IO.File]::ReadAllText($statePath) | ConvertFrom-Json
    $state = @{ session = $saved.session; token = $saved.token }
}
$filler = 0; $lost = 0; $damaged = 0
$boot = ''; $lastRecord = 0; $lastJob = ''
$session = Get-Session
if (-not $session) {
    Restore-Bells $root
    $state.session = ''
    Write-Host 'Waiting for the game. Start it now.'
}

try {
    while ($true) {
        $now = Get-Session
        if (-not $now) {
            if ($session) { break }
            Start-Sleep -Milliseconds 500
            continue
        }
        $session = $now
        if ($state.session -ne $session.id) {
            if (Test-Path -LiteralPath (Join-Path $root 'bells.parked')) {
                Write-Host 'The bells were still put away when this game started, so it cannot hear them.'
                Write-Host 'Quit the game, run probe.ps1, then start the game.'
                exit 1
            }
            # Too early, and the game has not listed its files yet: no bell would ever ring.
            if (-not $TestDir) { [void](Read-Host 'Game found. Press Enter here once your character is in the world') }
            Hide-Bells $root
            $state = @{ session = $session.id; token = '{0:x4}' -f (Get-Random -Maximum 65536) }
            Write-Text $statePath (ConvertTo-Json $state)
        }
        if (-not $announced) {
            $announced = $true
            Write-Host "Ready$(if ($Keys) { ', keys allowed' }). In the game, type:  /ws start $($state.token)"
        }

        $strip = Read-Strip
        if ($strip) {
            if ($strip.boot -ne $boot) {
                # First sight of this session. A job already showing may have been done
                # before this program was restarted, so leave it alone.
                $boot = $strip.boot; $lastRecord = 0; $lastJob = $strip.job
            }
            foreach ($line in $strip.records) {
                $n = [int]($line -split '\|')[0]
                if ($n -le $lastRecord) { continue }
                if ($lastRecord -gt 0 -and $n -gt $lastRecord + 1) {
                    $lost += $n - $lastRecord - 1
                    Write-Host "  missed $($n - $lastRecord - 1) records"
                }
                $lastRecord = $n
                Read-Record $line
            }
            # Remember the job first: whatever happens, it is never done twice.
            if ($strip.job -ne '-' -and $strip.job -ne $lastJob) {
                $lastJob = $strip.job
                Invoke-Job $strip
            }
        }
        Start-Sleep -Milliseconds 50
    }
    Restore-Bells $root
    Write-Host 'The game has closed. The bells are back for next time.'
} finally {
    Write-Host "Scores: $logPath"
}
