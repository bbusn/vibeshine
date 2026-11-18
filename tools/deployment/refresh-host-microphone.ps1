param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$drivers=@(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='MEDIA'"|Where-Object DeviceName -EQ 'Virtual Mic for AudioRelay')
if($drivers.Count -ne 1 -or !$drivers[0].IsSigned -or $drivers[0].DriverVersion -ne '1.0.2.0'){throw 'Expected the newly installed signed microphone'}
& pnputil.exe /restart-device $drivers[0].DeviceID
if($LASTEXITCODE){throw 'New microphone restart failed'}
Start-Sleep -Seconds 3
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
& "$repo\build\microphone-tools\vibeshine-microphone-endpoint.exe" --all
if($LASTEXITCODE){throw 'Endpoint query failed'}
@{secureBoot=[bool](Confirm-SecureBootUEFI);apolloService=(Get-Service ApolloService).Status.ToString()}
