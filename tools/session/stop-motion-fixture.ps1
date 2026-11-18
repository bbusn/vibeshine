$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
# Ends the motion fixture before its four minutes are over, leaving a still desktop.
Stop-ScheduledTask -TaskName MoonlightMotionFixture -ErrorAction SilentlyContinue
$stopped=0
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'"|Where-Object CommandLine -like '*motion-fixture.ps1*'|ForEach-Object {
    Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    $stopped++
}
@{stopped=$stopped}
