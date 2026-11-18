$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
# Which recording device Windows hands to applications right now, for each role,
# beside the capture endpoint the server feeds with the client's voice, and the
# capture endpoints that are active (one that is listed here is one Windows shows).
$tool='C:\ApolloMicrophoneTest\vibeshine-microphone-endpoint.exe'
$configured=(Get-ItemProperty 'HKLM:\SOFTWARE\Vibeshine\Microphone').CaptureEndpointId
$file=Join-Path $env:TEMP 'microphone-default-state.txt'
& $tool --save-defaults $file|Out-Null
if($LASTEXITCODE){throw 'Default endpoint query failed'}
$roles=@{}
foreach($line in Get-Content $file) {
    $parts=$line -split ' ',3
    if($parts[0] -eq '1'){$roles[$parts[1]]=$parts[2]}
}
$active=@(& $tool --all|Where-Object{$_ -like 'capture available=*'}|ForEach-Object{[string]$_})
@{configured=$configured;console=$roles['0'];multimedia=$roles['1'];communications=$roles['2']
  microphoneLeadsEveryRole=($roles['0'] -eq $configured -and $roles['1'] -eq $configured -and $roles['2'] -eq $configured)
  microphoneActive=[bool]($active|Where-Object{$_ -like "*id=$configured"});activeCapture=$active}
