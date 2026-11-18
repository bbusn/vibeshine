param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$matches=@(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='MEDIA'"|Where-Object {$_.DeviceName -like '*VB-Audio*' -or $_.DeviceName -like '*AudioRelay*' -or $_.DeviceName -like '*Vibeshine Microphone*'}|Select-Object DeviceName,DriverVersion,IsSigned,Signer,DeviceID)
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$tool=Join-Path $repo 'build\microphone-tools\vibeshine-microphone-endpoint.exe'
$endpoints=@(& $tool --all 2>&1|ForEach-Object {[string]$_})
@{secureBoot=[bool](Confirm-SecureBootUEFI);existingCableDrivers=$matches;apolloService=(Get-Service ApolloService).Status.ToString();endpoints=$endpoints;endpointQueryExit=$LASTEXITCODE}
