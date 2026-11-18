param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$snapshot=Join-Path $Backup ('maintenance-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $snapshot|Out-Null
Copy-Item -LiteralPath "$Installation\config" -Destination "$snapshot\config" -Recurse -Force
$clients=Assert-Pairings "$snapshot\config\sunshine_state.json" "$Installation\config\sunshine_state.json"
$snapshot|Set-Content "$Backup\active-maintenance-snapshot.txt" -Encoding UTF8
$apps=Get-Content "$Installation\config\apps.json" -Raw|ConvertFrom-Json
@{snapshot=$snapshot;clients=$clients;secureBoot=[bool](Confirm-SecureBootUEFI);applications=@($apps.apps|ForEach-Object {@{name=$_.name;uuid=$_.uuid}});displayDrivers=@(Get-PnpDevice -Class Display|Select-Object FriendlyName,Status,InstanceId);service=(Get-Service SunshineService).Status.ToString()}
