param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$root=Join-Path (Split-Path -Parent $repo) 'microphone-speech'
& "$PSScriptRoot\verify-host.ps1" -Installation $Installation -Backup $Backup -Repository $Repository
if(Test-Path "$Backup\active-validation-client.json"){throw 'Temporary validation client remains active'}
if([IO.File]::ReadAllText("$Installation\config\sunshine.conf") -notmatch '(?m)^dd_use_sunshine_virtual_display_driver\s*=\s*true\s*$'){throw 'Official Vibeshine display provider is not selected'}
$apps=Get-Content "$Installation\config\apps.json" -Raw|ConvertFrom-Json
if(@($apps.apps).Count -ne 1 -or $apps.apps[0].name -cne 'Bureau'){throw 'Unexpected applications remain in the host catalog'}
$officialDisplays=0
foreach($device in Get-PnpDevice -Class Display -PresentOnly){
  $ids=@((Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds').Data)
  if($ids -contains 'Root\MttVDD' -or $ids -contains 'ROOT\SUDOMAKER\SUDOVDA'){throw 'A retired virtual display device remains present'}
  if($ids -contains 'Root\SunshineVirtualDisplay' -and $device.Status -eq 'OK'){$officialDisplays++}
}
if($officialDisplays -ne 1){throw 'The official virtual display device is not healthy'}
$vm=Get-VM -Name ApolloMicrophone-Test
if($vm.State -ne 'Off'){
  $until=(Get-Date).AddSeconds(60)
  while($vm.State -ne 'Off' -and (Get-Date) -lt $until){Start-Sleep -Seconds 1;$vm=Get-VM -Name ApolloMicrophone-Test}
}
if($vm.State -ne 'Off'){
  # This owned disposable guest was already cleaned and asked to shut down.
  # Bound its shutdown rather than leaving the test environment running.
  $cleanup=Get-Content "$root\session-cleanup.json" -Raw|ConvertFrom-Json
  if(!$cleanup.guest_cleanup.ok -or !$cleanup.guest_shutdown.ok){throw 'Guest cleanup was not completed'}
  Stop-VM -VM $vm -TurnOff -Force
  $vm=Get-VM -Name ApolloMicrophone-Test
  if($vm.State -ne 'Off'){throw 'Owned test VM did not stop'}
}
$emulators=@(Get-CimInstance Win32_Process -Filter "Name='qemu-system-x86_64.exe'"|Where-Object {$_.CommandLine -match 'ApolloMicrophone_API30'})
if($emulators.Count){throw 'Owned test emulator is still running'}
$endpoint=& "$repo\build\microphone-tools\vibeshine-microphone-endpoint.exe" --all
if($LASTEXITCODE -ne 0){throw 'Microphone endpoint enumeration failed'}
if(($endpoint -join "`n") -notmatch 'Vibeshine Microphone'){throw 'Friendly microphone endpoint name is missing'}
$verification=Get-Content "$Backup\final-verification.json" -Raw|ConvertFrom-Json
$result=@{verified=$true;clients=$verification.pairedClients;secureBoot=[bool](Confirm-SecureBootUEFI);service=(Get-Service SunshineService).Status.ToString();vm=$vm.State.ToString();emulatorStopped=$true;temporaryClientRemoved=$true;officialDisplayProvider=$true;microphoneName='Vibeshine Microphone'}
$result|ConvertTo-Json|Set-Content "$root\final-host-health.json" -Encoding UTF8
$result
