$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$root='C:\ApolloMicrophoneTest\apollo'
$settings=Get-Content C:\ApolloMicrophoneTest\permission-settings.json -Raw|ConvertFrom-Json
if($settings.name -notmatch '^[a-z0-9-]+$'){throw 'Invalid fixture identity'}
$backup="$root\permission-backup-$($settings.name).json"
Stop-ScheduledTask -TaskName ApolloMicFullSessionServer -ErrorAction SilentlyContinue
$processes=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -EQ "$root\sunshine.exe")
$processes|Stop-Process -Force
foreach($process in $processes){$process.WaitForExit(10000)|Out-Null}
if($settings.action -eq 'restrict'){
  if(Test-Path $backup){throw 'Fixture backup already exists'}
  Copy-Item -LiteralPath "$root\lab-state.json" -Destination $backup
  $state=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
  foreach($client in $state.root.named_devices){
    $client|Add-Member -NotePropertyName perm -NotePropertyValue 16777216 -Force
    $client|Add-Member -NotePropertyName allow_client_commands -NotePropertyValue $false -Force
    $client|Add-Member -NotePropertyName enable_legacy_ordering -NotePropertyValue $true -Force
    $client|Add-Member -NotePropertyName migration_fixture -NotePropertyValue 'retain-me' -Force
  }
  $state|ConvertTo-Json -Depth 30|Set-Content "$root\lab-state.json" -Encoding UTF8
}elseif($settings.action -eq 'restore'){
  if(!(Test-Path $backup)){throw 'Fixture backup missing'}
  Copy-Item -LiteralPath $backup -Destination "$root\lab-state.json" -Force
}else{throw 'Unexpected fixture action'}
Start-ScheduledTask ApolloMicFullSessionServer
Start-Sleep -Seconds 5
'Permission fixture applied'
