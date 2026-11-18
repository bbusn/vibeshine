$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Restricted to the verified VM'}
$root='C:\ApolloMicrophoneTest\apollo'
Stop-ScheduledTask -TaskName ApolloMicFullSessionServer -ErrorAction SilentlyContinue
$processes=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq "$root\sunshine.exe")
$processes|Stop-Process -Force
foreach($process in $processes){$process.WaitForExit(15000)|Out-Null}
Start-Sleep -Seconds 1
Expand-Archive -LiteralPath 'C:\ApolloMicrophoneTest\vibeshine-payload.zip' -DestinationPath $root -Force
@{sha256=(Get-FileHash -LiteralPath "$root\sunshine.exe" -Algorithm SHA256).Hash;secureBootGuest=[bool](Confirm-SecureBootUEFI)}|ConvertTo-Json -Compress
