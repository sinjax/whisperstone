# Installs or updates the PC program alone, and the task that keeps it running. Safe while
# the game is open. install.ps1 runs this too.
# whisperstonew.exe is the same program built without a console, so there is no window to
# close by accident. It starts at sign-in, and within a minute if it ever stops.
$ErrorActionPreference = 'Stop'
$to = Join-Path $env:LOCALAPPDATA 'Whisperstone'
$exe = Join-Path $to 'whisperstone.exe'
$new = Join-Path (Split-Path $PSScriptRoot) 'companion\whisperstonew.exe'
if (-not (Test-Path $new)) { throw 'Build companion\whisperstonew.exe first (README.md).' }

if (Get-ScheduledTask Whisperstone -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask Whisperstone -Confirm:$false
}
Get-Process whisperstone -ErrorAction SilentlyContinue | Where-Object Path -eq $exe | ForEach-Object {
    Stop-Process -Id $_.Id
    $_.WaitForExit()
}
New-Item -ItemType Directory -Force $to | Out-Null
Copy-Item $new $exe

$me = "$env:USERDOMAIN\$env:USERNAME"
$triggers = (New-ScheduledTaskTrigger -AtLogOn -User $me),
    (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 1))
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit 0 -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -MultipleInstances IgnoreNew # the trigger of each minute does nothing while it runs
Register-ScheduledTask Whisperstone -Action (New-ScheduledTaskAction $exe 'run') -Trigger $triggers -Settings $settings `
    -Principal (New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive) | Out-Null
Start-ScheduledTask Whisperstone
