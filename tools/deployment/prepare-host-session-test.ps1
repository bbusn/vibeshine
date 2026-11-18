param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$root=Join-Path (Split-Path -Parent $repo) 'microphone-speech'
$candidate=Get-Content "$root\host-validation-client.json" -Raw|ConvertFrom-Json
if($candidate.name -ne 'Temporary local microphone validation' -or [uint32]$candidate.perm -ne 117440512 -or $candidate.uuid -notmatch '^[a-f0-9-]{36}$'){throw 'Unexpected temporary validation client'}
$statePath="$Installation\config\sunshine_state.json"
$before="$Backup\host-session-clients-before.json"
if(Test-Path "$Backup\active-validation-client.json"){throw 'A validation client is already active'}
Stop-Service SunshineService
try{
  Copy-Item -LiteralPath $statePath -Destination $before
  $state=Get-Content $statePath -Raw|ConvertFrom-Json
  if(@($state.root.named_devices|Where-Object {$_.uuid -eq $candidate.uuid -or $_.cert -ceq $candidate.cert}).Count){throw 'Validation identity collides with an existing client'}
  $count=@($state.root.named_devices).Count
  $state.root.named_devices=@($state.root.named_devices)+@($candidate)
  [IO.File]::WriteAllText("$statePath.validation.tmp",($state|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
  [IO.File]::Replace("$statePath.validation.tmp",$statePath,"$Backup\host-session-pre-add.json")
  $candidate|ConvertTo-Json -Depth 10|Set-Content "$Backup\active-validation-client.json" -Encoding UTF8
}finally{Start-Service SunshineService}
$until=(Get-Date).AddSeconds(90);$ready=$false
while((Get-Date) -lt $until){
  $xml=& curl.exe --silent --fail --max-time 3 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF'
  if($LASTEXITCODE -eq 0 -and $xml -match '<ApolloMicrophone>1</ApolloMicrophone>'){$ready=$true;break}
  Start-Sleep -Milliseconds 500
}
if(!$ready){throw 'Installed host did not become ready after authorizing the test client'}
$certificate=New-Object Security.Cryptography.X509Certificates.X509Certificate2("$Installation\config\credentials\cacert.pem")
[IO.File]::WriteAllBytes("$root\host-server-cert.der",$certificate.RawData)
@{host='10.0.2.2';sha256=(Get-FileHash "$Installation\sunshine.exe").Hash;originalClientCount=$count;temporaryClientUuid=$candidate.uuid;backup=$Backup}|ConvertTo-Json|Set-Content "$root\host-session-ready.json" -Encoding UTF8
@{temporaryValidationClientAdded=$true;existingClients=$count}
