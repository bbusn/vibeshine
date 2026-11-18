$ErrorActionPreference='Stop'
$peer=@((Get-NetFirewallRule -Name ApolloMicSession-UDP | Get-NetFirewallAddressFilter).RemoteAddress)
if($peer.Count -ne 1 -or $peer[0] -eq 'Any'){throw 'Expected one scoped lab peer'}
try {
    New-NetFirewallRule -Name ApolloMicSession-CutMic -DisplayName 'Apollo microphone lab temporary outage' -Direction Inbound -Action Block -Protocol UDP -LocalPort 48000 -RemoteAddress $peer[0] | Out-Null
    Start-Sleep -Seconds 5
} finally {Get-NetFirewallRule -Name ApolloMicSession-CutMic -ErrorAction SilentlyContinue|Remove-NetFirewallRule}
'Microphone network restored'
