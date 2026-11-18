$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$id=[DateTime]::UtcNow.Ticks.ToString()
@{id=$id}|ConvertTo-Json -Compress|Set-Content -LiteralPath 'C:\ApolloMicrophoneTest\input-fixture-command.tmp' -Encoding UTF8
Move-Item -LiteralPath 'C:\ApolloMicrophoneTest\input-fixture-command.tmp' -Destination 'C:\ApolloMicrophoneTest\input-fixture-command.json' -Force
$timer=[Diagnostics.Stopwatch]::StartNew()
do {
  try {$state=Get-Content -LiteralPath 'C:\ApolloMicrophoneTest\input-fixture-state.json' -Raw -Encoding UTF8|ConvertFrom-Json}
  catch {Start-Sleep -Milliseconds 50;continue}
  if($state.command -eq $id){$state;return}
  Start-Sleep -Milliseconds 100
}while($timer.Elapsed.TotalSeconds -lt 5)
throw 'Input receiver did not acknowledge the reset'
