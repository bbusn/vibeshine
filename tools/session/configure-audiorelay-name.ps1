$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
& C:\ApolloMicrophoneTest\vibeshine-microphone-endpoint.exe --configure-audiorelay
if($LASTEXITCODE){throw 'Microphone name configuration failed'}
& C:\ApolloMicrophoneTest\vibeshine-microphone-endpoint.exe --all
