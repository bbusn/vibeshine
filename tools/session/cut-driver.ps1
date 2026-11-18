$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$devices=@(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='MEDIA'"|Where-Object DeviceName -EQ 'Virtual Mic for AudioRelay')
if($devices.Count -ne 1 -or $devices[0].DriverVersion -ne '1.0.2.0'){throw 'Expected the signed test microphone'}
$id=$devices[0].DeviceID
try{
  & pnputil.exe /disable-device $id|Out-Null
  if($LASTEXITCODE){throw 'Test microphone disable failed'}
  Start-Sleep -Seconds 5
}finally{
  & pnputil.exe /enable-device $id|Out-Null
  if($LASTEXITCODE){throw 'Test microphone re-enable failed'}
}
if(!(Confirm-SecureBootUEFI)){throw 'Guest Secure Boot changed'}
'Signed microphone device restored'
