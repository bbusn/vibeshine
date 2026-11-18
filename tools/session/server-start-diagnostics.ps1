$ErrorActionPreference='Stop'
$root='C:\ApolloMicrophoneTest\apollo'
@{console=@(Get-Content "$root\server-console.log" -Tail 220 -ErrorAction SilentlyContinue|Where-Object {$_ -match 'Error:|Warning:|failed|CLIENT|control peer|stopping|encoder|Session|ping|timeout|packet|Failed'}|ForEach-Object {[string]$_});task=(Get-ScheduledTaskInfo ApolloMicFullSessionServer|Select-Object LastTaskResult);processes=@(Get-Process sunshine -ErrorAction SilentlyContinue|Select-Object Id,Path)}|ConvertTo-Json -Depth 4 -Compress
