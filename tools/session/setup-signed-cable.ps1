$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Restricted to the verified VM'}
$root='C:\ApolloMicrophoneTest'
if(!(Confirm-SecureBootUEFI)){throw 'Guest Secure Boot must be enabled for this test'}
Expand-Archive -LiteralPath "$root\vbcable.zip" -DestinationPath "$root\vbcable" -Force
& "$root\vibeshine-microphone-install.exe" "$root\vbcable\vbMmeCable64_win10.inf"
if($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3010){throw 'Signed cable installation failed'}
$needsReboot=$LASTEXITCODE -eq 3010
Start-Sleep -Seconds 3
& "$root\vibeshine-microphone-endpoint.exe" --configure
if($LASTEXITCODE){throw 'Virtual microphone endpoint setup failed'}
@{secureBootGuest=[bool](Confirm-SecureBootUEFI);rebootRequested=$needsReboot;devices=@(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='MEDIA'"|Where-Object DeviceName -Like '*VB-Audio*'|Select-Object DeviceName,IsSigned,Signer,DriverVersion)}|ConvertTo-Json -Depth 4 -Compress
