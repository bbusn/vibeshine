param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
if(!(Test-Path "$Backup\active-validation-client.json")){throw 'No owned validation session'}
try{
  New-NetFirewallRule -Name 'Vibeshine-Validation-CutMic' -DisplayName 'Temporary local microphone validation outage' -Direction Inbound -Action Block -Protocol UDP -LocalPort 48000 -RemoteAddress 127.0.0.1 -Program "$Installation\sunshine.exe"|Out-Null
  Start-Sleep -Seconds 5
}finally{Get-NetFirewallRule -Name 'Vibeshine-Validation-CutMic' -ErrorAction SilentlyContinue|Remove-NetFirewallRule}
'Local validation microphone network restored'
