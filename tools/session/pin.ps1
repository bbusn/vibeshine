$ErrorActionPreference='Stop'
$root='C:\ApolloMicrophoneTest\apollo'
$credential=Import-Clixml "$root\web-credential.clixml"
# Only this local guest request trusts the disposable Apollo certificate.
try {
@{username=$credential.UserName;password=$credential.GetNetworkCredential().Password} | ConvertTo-Json -Compress | Set-Content "$root\login.json" -Encoding ASCII
$login=& curl.exe --fail --silent --show-error --insecure -c "$root\lab-cookies.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\login.json') https://localhost:47990/api/auth/login
if($LASTEXITCODE){throw 'Lab login failed'}
'{"pin":"8237","name":"Microphone Session Lab"}' | Set-Content "$root\pin.json" -Encoding ASCII
$result=& curl.exe --silent --show-error --insecure -b "$root\lab-cookies.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\pin.json') https://localhost:47990/api/pin
$result
if($LASTEXITCODE){throw 'Lab PIN submission failed'}
} finally {
    foreach($name in @('login.json','lab-cookies.txt','pin.json')) {
        Remove-Item -LiteralPath (Join-Path $root $name) -Force -ErrorAction SilentlyContinue
    }
}
