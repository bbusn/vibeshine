if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
& C:\ApolloMicrophoneTest\vibeshine-microphone-endpoint.exe --all
