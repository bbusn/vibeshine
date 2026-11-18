$ErrorActionPreference='Stop'
$root='C:\ApolloMicrophoneTest\apollo'
Stop-ScheduledTask -TaskName ApolloMicFullSessionServer
Get-Process sunshine -ErrorAction SilentlyContinue | Where-Object Path -eq "$root\sunshine.exe" | Stop-Process
if(!(Select-String -LiteralPath "$root\lab.conf" -Pattern '^ping_timeout')) { Add-Content "$root\lab.conf" 'ping_timeout = 60000' }
Start-Sleep -Seconds 2
Start-ScheduledTask -TaskName ApolloMicFullSessionServer
Start-Sleep -Seconds 3
@{process=@(Get-Process sunshine -ErrorAction SilentlyContinue|Select-Object Id,SessionId)} | ConvertTo-Json -Compress
