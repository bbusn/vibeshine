$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned guest only'}
$root='C:\ApolloMicrophoneTest\apollo'
$settings=Get-Content 'C:\ApolloMicrophoneTest\release-pin.json' -Raw|ConvertFrom-Json
if($settings.pin -notmatch '^\d{4}$'){throw 'Invalid test PIN'}
$credential=Import-Clixml "$root\web-credential.clixml"
try{
  @{username=$credential.UserName;password=$credential.GetNetworkCredential().Password}|ConvertTo-Json -Compress|Set-Content "$root\login.json" -Encoding ASCII
  $login=& curl.exe --fail --silent --show-error --insecure -c "$root\lab-cookies.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\login.json') https://localhost:47990/api/auth/login
  if($LASTEXITCODE){throw 'Guest admin login failed'}
  @{pin=[string]$settings.pin;name='Moonlight signed release validation'}|ConvertTo-Json -Compress|Set-Content "$root\pin.json" -Encoding ASCII
  $result=& curl.exe --fail --silent --show-error --insecure -b "$root\lab-cookies.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\pin.json') https://localhost:47990/api/pin
  if($LASTEXITCODE){throw 'Guest PIN approval failed'}
  $result
}finally{
  foreach($name in @('login.json','lab-cookies.txt','pin.json')){Remove-Item -LiteralPath (Join-Path $root $name) -Force -ErrorAction SilentlyContinue}
  Remove-Item 'C:\ApolloMicrophoneTest\release-pin.json' -ErrorAction SilentlyContinue
}
