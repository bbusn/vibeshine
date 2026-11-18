$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$id=(Get-ItemProperty 'HKLM:\SOFTWARE\Vibeshine\Microphone').CaptureEndpointId
$guid=$id.Substring($id.LastIndexOf('.')+1)
$key="HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture\$guid\Properties"
Set-ItemProperty -LiteralPath $key -Name '{a45c254e-df1c-4efd-8020-67d146a850e0},2' -Value 'Vibeshine Microphone'
& C:\ApolloMicrophoneTest\vibeshine-microphone-endpoint.exe --all
