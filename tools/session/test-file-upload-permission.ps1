$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned guest only'}
# The "files sent to this PC" switch of the web interface, through the admin API
# it calls: turning it off and on changes the upload bit of the test client and
# nothing else, and the client listing reports it.
$root='C:\ApolloMicrophoneTest\apollo'
$fileUpload=262144
$credential=Import-Clixml "$root\web-credential.clixml"
$state=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
$candidate=Get-Content 'C:\ApolloMicrophoneTest\menu-test-client.json' -Raw|ConvertFrom-Json
$client=@($state.root.named_devices|Where-Object cert -CEQ $candidate.cert)
if($client.Count -ne 1){throw 'Expected one owned test client'}
$original=[uint32]$client[0].perm
function Stored(){
  $after=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
  return [uint32](@($after.root.named_devices|Where-Object uuid -EQ $client[0].uuid)[0].perm)
}
function UpdatePermission($value){
  @{uuid=$client[0].uuid;allow_file_upload=$value}|ConvertTo-Json -Compress|Set-Content "$root\upload-permission-request.json" -Encoding ASCII
  $answer=& curl.exe --silent --insecure -b "$root\upload-permission-cookie.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\upload-permission-request.json') https://localhost:47990/api/clients/update
  if($LASTEXITCODE -or !($answer|ConvertFrom-Json).status){throw 'Permission update failed'}
}
function Listed(){
  $answer=& curl.exe --silent --insecure -b "$root\upload-permission-cookie.txt" https://localhost:47990/api/clients/list
  if($LASTEXITCODE){throw 'Client listing failed'}
  $entry=@(($answer|ConvertFrom-Json).named_certs|Where-Object uuid -EQ $client[0].uuid)
  if($entry.Count -ne 1){throw 'The test client is missing from the listing'}
  return [bool]$entry[0].allow_file_upload
}
try {
  @{username=$credential.UserName;password=$credential.GetNetworkCredential().Password}|ConvertTo-Json -Compress|Set-Content "$root\upload-permission-login.json" -Encoding ASCII
  & curl.exe --fail --silent --insecure -c "$root\upload-permission-cookie.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\upload-permission-login.json') https://localhost:47990/api/auth/login|Out-Null
  if($LASTEXITCODE){throw 'Owned guest admin login failed'}
  $without=[uint32]($original -band [uint32]4294705151)
  $with=[uint32]($original -bor [uint32]$fileUpload)
  UpdatePermission $false
  if((Stored) -ne $without){throw 'Withdrawing the permission changed unrelated permissions'}
  if(Listed){throw 'The listing still reports the permission'}
  UpdatePermission $true
  if((Stored) -ne $with){throw 'Granting the permission changed unrelated permissions'}
  if(!(Listed)){throw 'The listing does not report the permission'}
  UpdatePermission ([bool]($original -band $fileUpload))
  if((Stored) -ne $original){throw 'Permission restore failed'}
  @{permissionToggle=$true;otherRightsPreserved=$true;listingReportsIt=$true;original=$original}
}finally {
  foreach($name in @('upload-permission-login.json','upload-permission-cookie.txt','upload-permission-request.json')){Remove-Item -LiteralPath (Join-Path $root $name) -Force -ErrorAction SilentlyContinue}
}
