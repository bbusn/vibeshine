$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$running=@((Get-Service AudioEndpointBuilder).DependentServices|Where-Object Status -EQ Running|ForEach-Object Name)
Stop-Service AudioEndpointBuilder -Force
Start-Service AudioEndpointBuilder
foreach($name in $running){Start-Service $name}
Start-Sleep -Seconds 3
& C:\ApolloMicrophoneTest\vibeshine-microphone-endpoint.exe --all
