$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned guest only'}
$root='C:\ApolloMicrophoneTest\apollo'
$credential=Import-Clixml "$root\web-credential.clixml"
$state=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
$candidate=Get-Content 'C:\ApolloMicrophoneTest\menu-test-client.json' -Raw|ConvertFrom-Json
$client=@($state.root.named_devices|Where-Object cert -CEQ $candidate.cert)
if($client.Count -ne 1){throw 'Expected one owned test client'}
$original=[uint32]$client[0].perm
function UpdatePermission($value){
  @{uuid=$client[0].uuid;allow_file_download=$value}|ConvertTo-Json -Compress|Set-Content "$root\file-permission-request.json" -Encoding ASCII
  $answer=& curl.exe --silent --insecure -b "$root\file-permission-cookie.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\file-permission-request.json') https://localhost:47990/api/clients/update
  if($LASTEXITCODE -or !($answer|ConvertFrom-Json).status){throw 'Permission update failed'}
}
try {
  @{username=$credential.UserName;password=$credential.GetNetworkCredential().Password}|ConvertTo-Json -Compress|Set-Content "$root\file-permission-login.json" -Encoding ASCII
  & curl.exe --fail --silent --insecure -c "$root\file-permission-cookie.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\file-permission-login.json') https://localhost:47990/api/auth/login|Out-Null
  if($LASTEXITCODE){throw 'Owned guest admin login failed'}
  UpdatePermission $false
  $after=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
  $permission=[uint32](@($after.root.named_devices|Where-Object uuid -EQ $client[0].uuid)[0].perm)
  if($permission -ne ($original -band (-bnot 524288))){throw 'Disabling downloads changed unrelated permissions'}
  UpdatePermission ([bool]($original -band 524288))
  $after=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
  if([uint32](@($after.root.named_devices|Where-Object uuid -EQ $client[0].uuid)[0].perm) -ne $original){throw 'Permission restore failed'}
  @{permissionToggle=$true;otherRightsPreserved=$true}
}finally {
  foreach($name in @('file-permission-login.json','file-permission-cookie.txt','file-permission-request.json')){Remove-Item -LiteralPath (Join-Path $root $name) -Force -ErrorAction SilentlyContinue}
}
