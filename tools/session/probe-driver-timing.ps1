$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$root='C:\ApolloMicrophoneTest'
$record=Start-Process "$root\apollo-microphone-probe.exe" -ArgumentList @('--record',"$root\driver-timing.wav",'15') -WindowStyle Hidden -PassThru -RedirectStandardOutput "$root\driver-record.log" -RedirectStandardError "$root\driver-record-error.log"
Start-Sleep -Seconds 2
& "$root\vibeshine-microphone-driver-probe.exe"
if($LASTEXITCODE){throw 'Driver timing probe failed'}
$record.WaitForExit(25000)|Out-Null
if($record.ExitCode){throw (Get-Content "$root\driver-record-error.log" -Raw)}
Get-Content "$root\driver-record.log"
