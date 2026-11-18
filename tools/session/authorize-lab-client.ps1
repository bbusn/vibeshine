$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Restricted to the disposable lab'}
$root='C:\ApolloMicrophoneTest\apollo'
$credential=Import-Clixml "$root\web-credential.clixml"
try {
    @{username=$credential.UserName;password=$credential.GetNetworkCredential().Password}|ConvertTo-Json -Compress|Set-Content "$root\login.json" -Encoding ASCII
    & curl.exe --fail --silent --insecure -c "$root\lab-cookies.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\login.json') https://localhost:47990/api/login | Out-Null
    if($LASTEXITCODE){throw 'Lab login failed'}
    $state=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
    $clients=@($state.root.named_devices | Where-Object name -Like 'Microphone Session Lab*')
    if(!$clients.Count){throw 'No named microphone test client found'}
    foreach($client in $clients) {
        @{uuid=$client.uuid;name=$client.name;perm=117440512;enable_legacy_ordering=$true;allow_client_commands=$false;always_use_virtual_display=$false} | ConvertTo-Json -Compress | Set-Content "$root\lab-permission.json" -Encoding ASCII
        $answer=& curl.exe --fail --silent --insecure -b "$root\lab-cookies.txt" -H 'Content-Type: application/json' --data-binary ('@'+$root+'\lab-permission.json') https://localhost:47990/api/clients/update
        if($LASTEXITCODE -or !($answer|ConvertFrom-Json).status){throw 'Lab client authorization failed'}
    }
    'Only named lab clients were granted list/view/launch permission'
} finally {
    foreach($name in @('login.json','lab-cookies.txt','lab-permission.json')){Remove-Item -LiteralPath (Join-Path $root $name) -Force -ErrorAction SilentlyContinue}
}
