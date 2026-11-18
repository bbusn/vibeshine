$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$timer=[Diagnostics.Stopwatch]::StartNew()
do {
  try {Get-Content -LiteralPath 'C:\ApolloMicrophoneTest\input-fixture-state.json' -Raw -Encoding UTF8|ConvertFrom-Json;return}
  catch {if($timer.Elapsed.TotalSeconds -gt 2){throw};Start-Sleep -Milliseconds 20}
}while($true)
