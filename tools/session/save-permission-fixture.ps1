$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$root='C:\ApolloMicrophoneTest\apollo'
$credential=Import-Clixml "$root\web-credential.clixml"
try{
  @{username=$credential.UserName;password=$credential.GetNetworkCredential().Password}|ConvertTo-Json -Compress|Set-Content "$root\fixture-login.json" -Encoding ASCII
  & curl.exe --fail --silent --insecure -c "$root\fixture-cookies.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\fixture-login.json') https://localhost:47990/api/auth/login|Out-Null
  if($LASTEXITCODE){throw 'Lab login failed'}
  $state=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
  @{uuid=$state.root.named_devices[0].uuid;enabled=$true}|ConvertTo-Json -Compress|Set-Content "$root\fixture-update.json" -Encoding ASCII
  $response=& curl.exe --fail --silent --insecure -b "$root\fixture-cookies.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\fixture-update.json') https://localhost:47990/api/clients/update
  if($LASTEXITCODE -or !($response|ConvertFrom-Json).status){throw 'Native client state save failed'}
  $saved=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
  foreach($client in $saved.root.named_devices){
    if([uint32]$client.perm -ne 16777216 -or [string]$client.allow_client_commands -ne 'false' -or [string]$client.enable_legacy_ordering -ne 'true' -or $client.migration_fixture -ne 'retain-me'){throw 'Apollo permission or metadata changed during native state save'}
  }
  @{nativeStateRoundtrip=$true;clients=@($saved.root.named_devices).Count}|ConvertTo-Json -Compress
}finally{
  foreach($name in @('fixture-login.json','fixture-cookies.txt','fixture-update.json')){Remove-Item -LiteralPath "$root\$name" -Force -ErrorAction SilentlyContinue}
}
