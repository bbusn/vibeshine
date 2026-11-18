param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$root=Join-Path (Split-Path -Parent $repo) 'microphone-speech'
$build=Join-Path $repo 'build\microphone-release'
$proof=Get-Content "$root\pairing-retry-verified.json" -Raw|ConvertFrom-Json
$hash=(Get-FileHash "$build\sunshine.exe").Hash
if(!$proof.passed -or $proof.sha256 -ne $hash){throw 'This server build has not passed the pairing retry regression'}
$display=Get-Content "$Installation\drivers\sunshine\local-install-result.json" -Raw|ConvertFrom-Json
if(!$display.ok -or !$display.selfTest -or !(Confirm-SecureBootUEFI)){throw 'Official display driver validation missing'}
$snapshot=([IO.File]::ReadAllText("$Backup\active-maintenance-snapshot.txt")).Trim()
New-Item -ItemType Directory -Path "$snapshot\before-pairing-fix" -Force|Out-Null
Copy-Item "$Installation\sunshine.exe" "$snapshot\before-pairing-fix\sunshine.exe"
Copy-Item "$Installation\config\sunshine.conf" "$snapshot\before-pairing-fix\sunshine.conf"
Copy-Item "$Installation\config\sunshine_state.json" "$snapshot\before-pairing-fix\sunshine_state.json"
$configuration=[IO.File]::ReadAllText("$Installation\config\sunshine.conf")
$configuration=[regex]::Replace($configuration,'(?m)^\s*dd_use_sunshine_virtual_display_driver\s*=.*$','dd_use_sunshine_virtual_display_driver = true')
$configuration=[regex]::Replace($configuration,'(?m)^\s*headless_mode\s*=.*\r?\n?','')
Stop-Service SunshineService
try{
  Copy-Item "$build\sunshine.exe" "$Installation\sunshine.exe" -Force
  [IO.File]::WriteAllText("$Installation\config\sunshine.conf",$configuration,[Text.UTF8Encoding]::new($false))
  Start-Service SunshineService
  $until=(Get-Date).AddSeconds(90);$ready=$false
  do{
    $xml=& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF'
    if($LASTEXITCODE -eq 0 -and $xml -match '<ApolloMicrophone>1</ApolloMicrophone>'){$ready=$true;break}
    Start-Sleep -Milliseconds 500
  }while((Get-Date) -lt $until)
  if(!$ready){throw 'Updated host did not become ready'}
  $count=Assert-Pairings "$snapshot\before-pairing-fix\sunshine_state.json" "$Installation\config\sunshine_state.json" -AllowAdditional
  $migration=Get-Content "$Backup\migration-result.json" -Raw|ConvertFrom-Json
  $migration.sha256=$hash
  $migration|ConvertTo-Json -Depth 5|Set-Content "$Backup\migration-result.json" -Encoding UTF8
  @{serverReady=$true;officialDisplayProvider=$true;clients=$count;sha256=$hash;secureBoot=[bool](Confirm-SecureBootUEFI)}
}catch{
  Stop-Service SunshineService -ErrorAction SilentlyContinue
  Copy-Item "$snapshot\before-pairing-fix\sunshine.exe" "$Installation\sunshine.exe" -Force
  Copy-Item "$snapshot\before-pairing-fix\sunshine.conf" "$Installation\config\sunshine.conf" -Force
  Start-Service SunshineService
  throw
}
