$ErrorActionPreference='Stop'
$peer=@((Get-NetFirewallRule -Name ApolloMicSession-UDP | Get-NetFirewallAddressFilter).RemoteAddress)
if($peer.Count -ne 1 -or $peer[0] -eq 'Any'){throw 'Expected one scoped lab peer'}
try {
    New-NetFirewallRule -Name ApolloMicSession-CutTCP -DisplayName 'Apollo lab session outage TCP' -Direction Inbound -Action Block -Protocol TCP -RemoteAddress $peer[0]|Out-Null
    New-NetFirewallRule -Name ApolloMicSession-CutUDP -DisplayName 'Apollo lab session outage UDP' -Direction Inbound -Action Block -Protocol UDP -RemoteAddress $peer[0]|Out-Null
    Start-Sleep -Seconds 18
} finally {Get-NetFirewallRule -Name ApolloMicSession-CutTCP,ApolloMicSession-CutUDP -ErrorAction SilentlyContinue|Remove-NetFirewallRule}
'Complete session network restored'
