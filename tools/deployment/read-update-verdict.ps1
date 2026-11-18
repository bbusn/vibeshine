# What became of the last update put under watch by install-stream-performance.ps1:
# committed, rolled back, or still being watched. The rollback folder is readable
# by administrators only, so this runs through the administrator window.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
$installation='C:\Program Files\MoonlightMic'
Assert-Installation $installation
$safety=Join-Path $installation 'rollback'
$report=[ordered]@{
    installedSha256=(Get-FileHash "$installation\sunshine.exe").Hash
    service=(Get-Service SunshineService).Status.ToString()
    underWatch=[bool](Get-ScheduledTask -TaskName 'VibeshineStreamUpdateWatchdog' -ErrorAction SilentlyContinue)
}
foreach($outcome in @('armed','committed','rolled-back','disarmed')) {
    $path=Join-Path $safety "$outcome.json"
    if(Test-Path -LiteralPath $path){$report[$outcome]=Get-Content -LiteralPath $path -Raw -Encoding UTF8|ConvertFrom-Json}
}
$state=Get-Content "$installation\config\sunshine_state.json" -Raw -Encoding UTF8|ConvertFrom-Json
$report.pairedClients=@($state.root.named_devices).Count
$report|ConvertTo-Json -Depth 5
