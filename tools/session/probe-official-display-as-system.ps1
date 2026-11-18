$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned guest only'}
$root='C:\ApolloMicrophoneTest'
@'
& C:\ApolloMicrophoneTest\official-display-driver\virtualdisplay_probe.exe --self-test-temp 1280 720 60 *> C:\ApolloMicrophoneTest\official-display-system-probe.log
$LASTEXITCODE|Set-Content C:\ApolloMicrophoneTest\official-display-system-probe.exit
'@|Set-Content "$root\system-display-probe.ps1" -Encoding ASCII
Remove-Item "$root\official-display-system-probe.exit" -ErrorAction SilentlyContinue
$action=New-ScheduledTaskAction -Execute powershell.exe -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File '+$root+'\system-display-probe.ps1')
$principal=New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName ApolloMicOfficialDisplayProbe -Action $action -Principal $principal -Force|Out-Null
try{
  Start-ScheduledTask -TaskName ApolloMicOfficialDisplayProbe
  $until=(Get-Date).AddSeconds(70)
  while(!(Test-Path "$root\official-display-system-probe.exit") -and (Get-Date) -lt $until){Start-Sleep -Milliseconds 250}
  if(!(Test-Path "$root\official-display-system-probe.exit")){throw 'SYSTEM display probe timed out'}
  $code=[int]([IO.File]::ReadAllText("$root\official-display-system-probe.exit").Trim())
  $log=[IO.File]::ReadAllText("$root\official-display-system-probe.log")
  @{exitCode=$code;log=$log;secureBoot=[bool](Confirm-SecureBootUEFI)}
}finally{Unregister-ScheduledTask -TaskName ApolloMicOfficialDisplayProbe -Confirm:$false}
