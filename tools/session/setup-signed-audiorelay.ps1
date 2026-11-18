$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Restricted to the verified VM'}
$root='C:\ApolloMicrophoneTest'
if(!(Confirm-SecureBootUEFI)){throw 'Guest Secure Boot must be enabled'}
if(!(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='MEDIA'"|Where-Object DeviceName -Like '*AudioRelay*')){
  & "$root\vibeshine-microphone-endpoint.exe" --restore-cable-names
  if($LASTEXITCODE){throw 'Could not restore the test cable names'}
}
Expand-Archive -LiteralPath "$root\audiorelay-microphone.zip" -DestinationPath "$root\audiorelay-microphone" -Force
& "$root\vibeshine-microphone-install.exe" "$root\audiorelay-microphone\audiorelay.virtual-mic.inf"
if($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3010){throw 'Signed microphone installation failed'}
$needsReboot=$LASTEXITCODE -eq 3010
Start-Sleep -Seconds 3
& "$root\vibeshine-microphone-endpoint.exe" --configure-audiorelay
if($LASTEXITCODE){throw 'Microphone endpoint setup failed'}
$devices=@(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='MEDIA'"|Where-Object DeviceName -Like '*AudioRelay*'|Select-Object DeviceName,IsSigned,Signer,DriverVersion)
if(!$devices.Count -or @($devices|Where-Object {!$_.IsSigned -or $_.DriverVersion -ne '1.0.2.0'}).Count){throw 'Unexpected microphone driver'}
@{secureBootGuest=[bool](Confirm-SecureBootUEFI);rebootRequested=$needsReboot;devices=$devices}|ConvertTo-Json -Depth 4 -Compress
