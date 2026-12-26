# Installs Whisperstone, or updates it: the add-on into the game, the program into
# %LOCALAPPDATA%\Whisperstone, and a task that starts it, without a window, when you sign
# in to Windows. It has to run on the desktop the game is on, to see the screen.
# Needs companion\whisperstone.exe (README.md) and the game closed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$to = Join-Path $env:LOCALAPPDATA 'Whisperstone'
$exe = Join-Path $to 'whisperstone.exe'
if (Get-Process Wow -ErrorAction SilentlyContinue) { throw 'Quit World of Warcraft first.' }

foreach ($name in 'WhisperstoneProbe', 'Whisperstone') { # the first is stage 1's test program
    if (Get-ScheduledTask $name -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask $name
        Unregister-ScheduledTask $name -Confirm:$false
    }
}
Get-Process whisperstone -ErrorAction SilentlyContinue | Where-Object Path -eq $exe | ForEach-Object {
    Stop-Process -Id $_.Id
    $_.WaitForExit()
}
New-Item -ItemType Directory -Force $to | Out-Null
Copy-Item (Join-Path $repo 'companion\whisperstone.exe') $exe
& $exe install (Join-Path $repo 'addon\Whisperstone')
if ($LASTEXITCODE) { throw 'The add-on was not installed.' }

$run = "& '$exe' run *> '$to\whisperstone.log'"
$action = New-ScheduledTaskAction powershell.exe "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"$run`""
$me = "$env:USERDOMAIN\$env:USERNAME"
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit 0 -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -MultipleInstances IgnoreNew -RestartCount 10 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask Whisperstone -Action $action -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $me) -Settings $settings `
    -Principal (New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive) | Out-Null
Start-ScheduledTask Whisperstone
Write-Output 'Installed. In the game: /ws start, then /ws pair for the phone.'
