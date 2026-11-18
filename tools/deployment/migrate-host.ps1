param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
if(!(Confirm-SecureBootUEFI)){throw 'Secure Boot must remain enabled'}
if(Get-Service SunshineService -ErrorAction SilentlyContinue){throw 'A Sunshine service already exists; inspect before migrating'}
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$workspace=Split-Path -Parent $repo
$proof=Get-Content (Join-Path $workspace 'microphone-speech\direct-complete-result.json') -Raw|ConvertFrom-Json
$build=Join-Path $repo 'build\microphone-release'
$hash=(Get-FileHash -LiteralPath "$build\sunshine.exe" -Algorithm SHA256).Hash
if(!$proof.passed -or $proof.route -ne 'direct' -or $proof.apollo_sha256 -ne $hash){throw 'Exact server build has not passed the complete direct VM test'}
foreach($name in @('sunshine_wgc_capture.exe','sunshine_display_helper.exe','sunshinesvc.exe')){
  if(!(Test-Path -LiteralPath "$build\tools\$name")){throw "Required runtime helper missing: $name"}
}
$snapshot=Join-Path $Backup ('switch-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $snapshot|Out-Null
Copy-Item -LiteralPath $Installation -Destination "$snapshot\installation" -Recurse -Force
$state="$Installation\config\sunshine_state.json"
$original="$snapshot\installation\config\sunshine_state.json"
$clientCount=Assert-Pairings $original $state
$certs=@{};foreach($name in @('cacert.pem','cakey.pem')){$certs[$name]=(Get-FileHash -LiteralPath "$Installation\config\credentials\$name").Hash}
$watchdog=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSScriptRoot+'\rollback-watchdog.ps1"'),'-Installation',('"'+$Installation+'"'),'-Snapshot',('"'+$snapshot+'"'))
$stoppedAt=[DateTime]::UtcNow
try{
  Stop-Service ApolloService
  (Get-Service ApolloService).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(35))
  $old=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -EQ "$Installation\sunshine.exe")
  foreach($process in $old){if(!$process.WaitForExit(15000)){Stop-Process -Id $process.Id -Force;$process.WaitForExit(5000)|Out-Null}}
  # Take the final pairing/config snapshot after graceful service shutdown.
  Copy-Item -LiteralPath "$Installation\config" -Destination "$snapshot\installation" -Recurse -Force
  $clientCount=Assert-Pairings $original $state
  # Apollo clients retain their SudoVDA display identities. Vibeshine defaults
  # to its bundled provider, which cannot inspect the existing SudoVDA catalog.
  $configuration="$Installation\config\sunshine.conf"
  $configurationText=[IO.File]::ReadAllText($configuration)
  $providerKey='dd_use_sunshine_virtual_display_driver'
  if($configurationText -match "(?m)^\s*$providerKey\s*="){
    $configurationText=[regex]::Replace($configurationText,"(?m)^\s*$providerKey\s*=.*$","$providerKey = false")
  }else{$configurationText=$configurationText.TrimEnd()+"`r`n$providerKey = false`r`n"}
  [IO.File]::WriteAllText($configuration,$configurationText,[Text.UTF8Encoding]::new($false))
  foreach($path in @(Get-ChildItem -LiteralPath $build -File|Where-Object {$_.Extension -in @('.exe','.dll')}|ForEach-Object FullName)){Copy-Item -LiteralPath $path -Destination $Installation -Force}
  foreach($folder in @('assets','tools','plugins')){
    if(Test-Path -LiteralPath "$build\$folder"){
      New-Item -ItemType Directory -Path "$Installation\$folder" -Force|Out-Null
      foreach($item in Get-ChildItem -LiteralPath "$build\$folder" -Force|Where-Object Name -NE 'CMakeFiles'){Copy-Item -LiteralPath $item.FullName -Destination "$Installation\$folder" -Recurse -Force}
    }
  }
  Copy-Item -LiteralPath (Join-Path $workspace 'microphone-deps\msys64\ucrt64\bin\zlib1.dll') -Destination $Installation -Force
  Set-Service ApolloService -StartupType Disabled
  'Owned service creation'|Set-Content "$snapshot\created-sunshine-service.txt"
  New-Service -Name SunshineService -DisplayName 'Vibeshine' -BinaryPathName ('"'+$Installation+'\tools\sunshinesvc.exe"') -StartupType Automatic -Description 'Vibeshine streaming server with signed virtual microphone'|Out-Null
  & sc.exe failure SunshineService reset= 86400 actions= restart/5000/restart/15000/restart/30000|Out-Null
  if($LASTEXITCODE){throw 'Service recovery configuration failed'}
  foreach($protocol in @('TCP','UDP')){
    $ports=if($protocol -eq 'TCP'){@(47984,47989,47990,48010)}else{@(47998,47999,48000,48002,48010)}
    New-NetFirewallRule -Name "Vibeshine-Microphone-$protocol" -DisplayName "Vibeshine streaming $protocol" -Direction Inbound -Action Allow -Program "$Installation\sunshine.exe" -Protocol $protocol -LocalPort $ports -Profile Any|Out-Null
  }
  Start-Service SunshineService
  (Get-Service SunshineService).WaitForStatus('Running',[TimeSpan]::FromSeconds(30))
  $ready=$false;$until=(Get-Date).AddSeconds(90)
  while((Get-Date) -lt $until){
    $xml=& curl.exe --silent --fail --max-time 3 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF'
    if($LASTEXITCODE -eq 0 -and $xml -match '<ApolloMicrophone>1</ApolloMicrophone>'){$ready=$true;break}
    Start-Sleep -Milliseconds 500
  }
  if(!$ready){throw 'Vibeshine HTTP and microphone capability did not become ready'}
  $clientCount=Assert-Pairings $original $state
  foreach($name in $certs.Keys){if((Get-FileHash -LiteralPath "$Installation\config\credentials\$name").Hash -ne $certs[$name]){throw 'Host TLS identity changed'}}
  if((Get-FileHash -LiteralPath "$Installation\sunshine.exe").Hash -ne $hash){throw 'Installed binary differs from tested binary'}
  $processes=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -EQ "$Installation\sunshine.exe")
  if($processes.Count -ne 1){throw 'Expected exactly one installed server process'}
  $result=@{installed='Vibeshine';sha256=$hash;clientCount=$clientCount;pairingsAndPermissionsPreserved=$true;tlsIdentityPreserved=$true;secureBoot=[bool](Confirm-SecureBootUEFI);downtimeSeconds=([DateTime]::UtcNow-$stoppedAt).TotalSeconds;service='SunshineService';serviceState=(Get-Service SunshineService).Status.ToString();snapshot=$snapshot;processId=$processes[0].Id}
  $result|ConvertTo-Json|Set-Content "$snapshot\committed.json" -Encoding UTF8
  $result|ConvertTo-Json|Set-Content (Join-Path $Backup 'migration-result.json') -Encoding UTF8
  $result
}catch{
  $failure=$_.Exception.Message
  Restore-Apollo $Installation $snapshot
  throw "Migration rolled back: $failure"
}
