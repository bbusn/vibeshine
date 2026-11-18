param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$workspace=Split-Path -Parent $repo
if($Installation -ne 'C:\Program Files\MoonlightMic'){throw 'Unexpected installation'}
if(!(Confirm-SecureBootUEFI)){throw 'Secure Boot must remain enabled'}
$driver=Join-Path $workspace 'microphone-deps\audiorelay\drivers-extracted\app\drivers\AudioRelayVirtualMic'
$manifest=Get-Content (Join-Path $workspace 'microphone-speech\driver-package-manifest.json') -Raw|ConvertFrom-Json
foreach($entry in $manifest.files|Where-Object name -ne 'audiorelay-0.27.5.exe'){
  if((Get-FileHash -LiteralPath (Join-Path $driver $entry.name) -Algorithm SHA256).Hash -ne $entry.sha256){throw 'Microphone package hash mismatch'}
}
$signTool='C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x64\signtool.exe'
foreach($name in @('virtual-mic.sys','audiorelay.virtual-mic.inf')){
  & $signTool verify /kp /c "$driver\audiorelay.cat" "$driver\$name" | Out-Null
  if($LASTEXITCODE){throw 'Microsoft kernel package verification failed'}
}
$tools=Join-Path $repo 'build\microphone-tools'
$defaults=Join-Path $Backup 'audio-defaults-before-microphone.txt'
if(!(Test-Path $defaults)){
  & "$tools\vibeshine-microphone-endpoint.exe" --save-defaults $defaults
  if($LASTEXITCODE){throw 'Audio defaults backup failed'}
}
& "$tools\vibeshine-microphone-install.exe" "$driver\audiorelay.virtual-mic.inf"
if($LASTEXITCODE -ne 0){throw "Microphone driver installation requires attention: $LASTEXITCODE"}
Start-Sleep -Seconds 3
try {
  & "$tools\vibeshine-microphone-endpoint.exe" --configure-audiorelay
  if($LASTEXITCODE){throw 'Microphone endpoint configuration failed'}
} finally {
  & "$tools\vibeshine-microphone-endpoint.exe" --restore-defaults $defaults
  if($LASTEXITCODE){throw 'Audio defaults restoration failed'}
}
$drivers=@(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='MEDIA'"|Where-Object DeviceName -Like '*AudioRelay*')
if($drivers.Count -ne 1 -or !$drivers[0].IsSigned -or $drivers[0].DriverVersion -ne '1.0.2.0'){throw 'Unexpected installed microphone driver'}
$device=Get-CimInstance Win32_PnPEntity|Where-Object PNPDeviceID -eq $drivers[0].DeviceID
if(!$device -or $device.ConfigManagerErrorCode -ne 0){throw 'Microphone device is not healthy'}
$service=Get-CimInstance Win32_SystemDriver -Filter "Name='audiorelay_virtualmic'"
if($service.State -ne 'Running'){throw 'Microphone kernel service is not running'}
$result=@{secureBoot=[bool](Confirm-SecureBootUEFI);deviceHealthy=$true;driverVersion=$drivers[0].DriverVersion;signer=$drivers[0].Signer;microphoneService=$service.State;apolloService=(Get-Service ApolloService).Status.ToString();endpoint=(Get-ItemProperty 'HKLM:\SOFTWARE\Vibeshine\Microphone').CaptureEndpointId;defaultEndpointsRestored=$true}
$result|ConvertTo-Json|Set-Content (Join-Path $Backup 'microphone-install-result.json') -Encoding UTF8
$result
