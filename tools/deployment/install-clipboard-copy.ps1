param([switch]$Elevated)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worktrees=Split-Path -Parent $repo
$resultPath=Join-Path $worktrees 'microphone-speech\clipboard-install-result.json'
if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  if($Elevated){throw 'Elevation was not granted'}
  $child=Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSCommandPath+'"'),'-Elevated')
  if(Test-Path -LiteralPath $resultPath){Get-Content -LiteralPath $resultPath -Raw -Encoding UTF8}
  exit $child.ExitCode
}
. "$PSScriptRoot\migration-common.ps1"
$installation='C:\Program Files\MoonlightMic'
Assert-Installation $installation
$build=Join-Path $repo 'build\microphone-release'
$manifest=Get-Content -LiteralPath "$worktrees\microphone-speech\clipboard-build.json" -Raw -Encoding UTF8|ConvertFrom-Json
if($manifest.serverSha256 -ne (Get-FileHash "$build\sunshine.exe").Hash){throw 'Server build changed since packaging'}
if(!(Confirm-SecureBootUEFI)){throw 'Secure Boot must remain enabled'}
$backupRoot=Join-Path $worktrees 'apollo-deployment\backup-20261104-082746'
$snapshot=Join-Path $backupRoot ('maintenance-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $snapshot|Out-Null
Copy-Item -LiteralPath "$installation\sunshine.exe" -Destination "$snapshot\sunshine.exe"
Copy-Item -LiteralPath "$installation\assets\web" -Destination "$snapshot\web" -Recurse
Copy-Item -LiteralPath "$backupRoot\migration-result.json" -Destination "$snapshot\migration-result.json"
$timer=[Diagnostics.Stopwatch]::StartNew()
$changed=@()
Stop-Service SunshineService
try {
  # Snapshot after shutdown, so the server's final state save is included.
  Copy-Item -LiteralPath "$installation\config" -Destination "$snapshot\config" -Recurse
  $statePath="$installation\config\sunshine_state.json"
  $state=Get-Content -LiteralPath $statePath -Raw -Encoding UTF8|ConvertFrom-Json
  # Enable the newly requested copy action for the two existing Moonlight clients only.
  $moonlightClients=@('F42FD055-CBDE-6004-0206-0974C3F6E827','B8B2A81A-784F-670E-3D81-4CF13121B35D')
  foreach($client in @($state.root.named_devices)) {
    if($client.uuid -in $moonlightClients -and ([uint32]$client.perm -band 0x1000) -and !([uint32]$client.perm -band 0x20000)) {
      $client.perm=[uint32]$client.perm -bor 0x20000
      $changed+=@([string]$client.uuid)
    }
  }
  $json=$state|ConvertTo-Json -Depth 64
  [IO.File]::WriteAllText("$snapshot\expected-state.json",$json,[Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText("$statePath.copy.tmp",$json,[Text.UTF8Encoding]::new($false))
  [IO.File]::Replace("$statePath.copy.tmp",$statePath,"$snapshot\state-before-copy.json")
  Copy-Item -LiteralPath "$build\sunshine.exe" -Destination "$installation\sunshine.exe" -Force
  foreach($item in Get-ChildItem -LiteralPath "$build\assets\web" -Force){Copy-Item -LiteralPath $item.FullName -Destination "$installation\assets\web" -Recurse -Force}
  Start-Service SunshineService
  $ready=$false
  do {
    $xml=(& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF') -join "`n"
    if($LASTEXITCODE -eq 0 -and $xml -match '<RuntimeBitrate>1</RuntimeBitrate>'){$ready=$true;break}
    Start-Sleep -Milliseconds 500
  }while($timer.Elapsed.TotalSeconds -lt 90)
  if(!$ready){throw 'Updated server did not become ready'}
  $count=Assert-Pairings "$snapshot\expected-state.json" $statePath -AllowAdditional
  foreach($name in @('cacert.pem','cakey.pem')) {
    if((Get-FileHash "$snapshot\config\credentials\$name").Hash -ne (Get-FileHash "$installation\config\credentials\$name").Hash){throw 'TLS identity changed'}
  }
  $migration=Get-Content "$backupRoot\migration-result.json" -Raw -Encoding UTF8|ConvertFrom-Json
  $migration.sha256=$manifest.serverSha256
  $migration|Add-Member -NotePropertyName current_pairing_baseline -NotePropertyValue "$snapshot\expected-state.json" -Force
  $migration|ConvertTo-Json -Depth 16|Set-Content "$backupRoot\migration-result.json" -Encoding UTF8
  $snapshot|Set-Content "$backupRoot\active-maintenance-snapshot.txt" -Encoding UTF8
  @{installed=$true;clientsPreserved=$count;copyEnabledClients=$changed.Count;serverSha256=$manifest.serverSha256;secureBoot=[bool](Confirm-SecureBootUEFI);elapsedSeconds=[Math]::Round($timer.Elapsed.TotalSeconds,1)}|ConvertTo-Json|Set-Content -LiteralPath $resultPath -Encoding UTF8
} catch {
  $failure=$_.Exception.Message
  Stop-Service SunshineService -ErrorAction SilentlyContinue
  Copy-Item -LiteralPath "$snapshot\sunshine.exe" -Destination "$installation\sunshine.exe" -Force
  foreach($item in Get-ChildItem -LiteralPath "$snapshot\web" -Force){Copy-Item -LiteralPath $item.FullName -Destination "$installation\assets\web" -Recurse -Force}
  if(Test-Path -LiteralPath "$snapshot\config\sunshine_state.json") {
    # Remove only this installation's grants; retain any intervening client appairage.
    $latest=Get-Content -LiteralPath "$installation\config\sunshine_state.json" -Raw -Encoding UTF8|ConvertFrom-Json
    foreach($client in @($latest.root.named_devices)) {
      if($client.uuid -in $changed){$client.perm=[uint32]$client.perm -band [uint32]4294836223}
    }
    [IO.File]::WriteAllText("$installation\config\sunshine_state.json",($latest|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
  }
  Copy-Item -LiteralPath "$snapshot\migration-result.json" -Destination "$backupRoot\migration-result.json" -Force
  Start-Service SunshineService
  @{installed=$false;rolledBack=$true;error=$failure}|ConvertTo-Json|Set-Content -LiteralPath $resultPath -Encoding UTF8
  throw
}
