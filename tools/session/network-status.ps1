$ErrorActionPreference='Stop'
@{addresses=@(Get-NetIPAddress -AddressFamily IPv4 | Select-Object IPAddress,InterfaceAlias);rules=@(Get-NetFirewallRule -Name 'ApolloMicSession-*' | Select-Object Name,Enabled,Action);listeners=@(Get-NetTCPConnection -State Listen | Where-Object LocalPort -In 47984,47989,47990,48010 | Select-Object LocalAddress,LocalPort)} | ConvertTo-Json -Compress -Depth 4
