param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$matches=@(Get-CimInstance Win32_Process -Filter "Name='rundll32.exe'"|Where-Object {$_.ParentProcessId -eq 48668 -and $_.CommandLine -match 'mmsys\.cpl'})
foreach($process in $matches){Stop-Process -Id $process.ProcessId}
@{closedOwnedAudioDialogs=$matches.Count}
