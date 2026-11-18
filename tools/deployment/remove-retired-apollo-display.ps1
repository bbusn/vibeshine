param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$root=Join-Path (Split-Path -Parent $repo) 'microphone-speech'
$proof=Get-Content "$root\installed-host-result.json" -Raw|ConvertFrom-Json
if(!$proof.passed -or [DateTimeOffset]::FromUnixTimeSeconds([long]$proof.completed_utc).UtcDateTime -lt (Get-Item "$Installation\config\sunshine.conf").LastWriteTimeUtc){throw 'The current official-display configuration has not passed host session tests'}
if([IO.File]::ReadAllText("$Installation\config\sunshine.conf") -notmatch '(?m)^dd_use_sunshine_virtual_display_driver\s*=\s*true\s*$'){throw 'Official display provider is not selected'}
$legacy=@()
$official=@()
foreach($device in Get-PnpDevice -Class Display -PresentOnly){
  $ids=@((Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds').Data)
  if($ids -contains 'ROOT\SUDOMAKER\SUDOVDA'){$legacy+=@($device)}
  if($device.InstanceId -eq 'ROOT\DISPLAY\0000' -and $ids -contains 'Root\MttVDD'){
    $provider=[string](Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_DriverProvider').Data
    if($provider -ne 'MikeTheTech'){throw 'Original virtual display publisher changed'}
    $legacy+=@($device)
  }
  if($ids -contains 'Root\SunshineVirtualDisplay'){$official+=@($device)}
}
if($official.Count -ne 1 -or $official[0].Status -ne 'OK'){throw 'Healthy official display driver not found'}
if($legacy.Count -gt 1){throw 'Multiple legacy display devices require explicit identification'}
$snapshot=([IO.File]::ReadAllText("$Backup\active-maintenance-snapshot.txt")).Trim()
$reboot=$false
foreach($device in $legacy){
  $inf=[string](Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_DriverInfPath').Data
  if($inf -notmatch '^oem\d+\.inf$'){throw 'Legacy display INF identity is invalid'}
  $export=Join-Path $snapshot 'retired-virtual-display-package'
  New-Item -ItemType Directory -Path $export -Force|Out-Null
  & pnputil.exe /export-driver $inf $export|Out-Null
  if($LASTEXITCODE -ne 0){throw 'Cannot back up the retired display driver'}
  $exported=@(Get-ChildItem -LiteralPath $export -Recurse -Filter '*.inf')
  if($exported.Count -ne 1){throw 'Legacy driver export is ambiguous'}
  $exportedText=[IO.File]::ReadAllText($exported[0].FullName)
  if($exportedText.IndexOf('Root\MttVDD',[StringComparison]::OrdinalIgnoreCase) -lt 0 -and $exportedText.IndexOf('Root\SudoMaker\SudoVDA',[StringComparison]::OrdinalIgnoreCase) -lt 0){throw 'Exported package does not match the identified legacy virtual display'}
  & pnputil.exe /remove-device $device.InstanceId|Out-Null
  if($LASTEXITCODE -notin @(0,3010)){throw 'Legacy display device removal failed'}
  if($LASTEXITCODE -eq 3010){$reboot=$true}
  & pnputil.exe /delete-driver $inf /uninstall|Out-Null
  if($LASTEXITCODE -notin @(0,3010)){throw 'Legacy display package removal failed'}
  if($LASTEXITCODE -eq 3010){$reboot=$true}
}
$payload=Join-Path $Installation 'drivers\sudovda'
if($legacy.Count -and (Test-Path -LiteralPath $payload)){
  $sourcePath=[IO.Path]::GetFullPath($payload)
  $destinationPath=[IO.Path]::GetFullPath((Join-Path $snapshot 'retired-sudovda-files'))
  if($sourcePath -ne 'C:\Program Files\MoonlightMic\drivers\sudovda' -or !$destinationPath.StartsWith([IO.Path]::GetFullPath($Backup)+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Retired driver file move is outside the expected installation and backup'}
  if((Get-Item -LiteralPath $sourcePath).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Retired driver directory is a reparse point'}
  Move-Item -LiteralPath $sourcePath -Destination $destinationPath
}
$count=Assert-Pairings "$snapshot\config\sunshine_state.json" "$Installation\config\sunshine_state.json" -AllowAdditional
@{retiredApolloDisplayDevicesRemoved=$legacy.Count;officialDisplayHealthy=$true;clientsPreserved=$count;restartRequired=$reboot;secureBoot=[bool](Confirm-SecureBootUEFI)}
