param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$root=Join-Path (Split-Path -Parent $repo) 'microphone-speech'
$build=Join-Path $repo 'build\microphone-release'
$proof=Get-Content "$root\session-menu-proof.json" -Raw|ConvertFrom-Json
$hash=(Get-FileHash "$build\sunshine.exe").Hash
if(!$proof.passed -or $proof.serverSha256 -ne $hash){throw 'The exact server build must pass the complete session/file test first'}
if($proof.pickerSha256 -ne (Get-FileHash "$build\tools\moonlight-file-picker.exe").Hash){throw 'The picker does not match the validated server'}
$snapshot=([IO.File]::ReadAllText("$Backup\active-maintenance-snapshot.txt")).Trim()
if(!$snapshot.StartsWith($Backup+'\maintenance-',[StringComparison]::OrdinalIgnoreCase)){throw 'Unexpected backup snapshot'}
$clients=Assert-Pairings "$snapshot\config\sunshine_state.json" "$Installation\config\sunshine_state.json" -AllowAdditional
Copy-Item "$Installation\sunshine.exe" "$snapshot\sunshine.exe"
Copy-Item "$Backup\migration-result.json" "$snapshot\migration-result.json"
Copy-Item "$Installation\assets\web" "$snapshot\web" -Recurse
$hadPicker=Test-Path "$Installation\tools\moonlight-file-picker.exe"
if($hadPicker){Copy-Item "$Installation\tools\moonlight-file-picker.exe" "$snapshot\moonlight-file-picker.exe"}
$timer=[Diagnostics.Stopwatch]::StartNew()
Stop-Service SunshineService
try {
  Copy-Item "$build\sunshine.exe" "$Installation\sunshine.exe" -Force
  Copy-Item "$build\tools\moonlight-file-picker.exe" "$Installation\tools\moonlight-file-picker.exe" -Force
  foreach($item in Get-ChildItem -LiteralPath "$build\assets\web" -Force){Copy-Item -LiteralPath $item.FullName -Destination "$Installation\assets\web" -Recurse -Force}
  & "$PSScriptRoot\grant-file-picker-access.ps1" -Installation $Installation -Backup $Backup -Repository $Repository|Out-Null
  Start-Service SunshineService
  $ready=$false
  do {
    $xml=(& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF') -join "`n"
    if($LASTEXITCODE -eq 0 -and $xml -match '<RuntimeBitrate>1</RuntimeBitrate>'){$ready=$true;break}
    Start-Sleep -Milliseconds 500
  }while($timer.Elapsed.TotalSeconds -lt 90)
  if(!$ready){throw 'Updated host did not become ready'}
  $clients=Assert-Pairings "$snapshot\config\sunshine_state.json" "$Installation\config\sunshine_state.json" -AllowAdditional
  foreach($name in @('cacert.pem','cakey.pem')){
    if((Get-FileHash "$snapshot\config\credentials\$name").Hash -ne (Get-FileHash "$Installation\config\credentials\$name").Hash){throw 'TLS identity changed'}
  }
  if(!(Confirm-SecureBootUEFI) -or (Get-CimInstance Win32_SystemDriver -Filter "Name='audiorelay_virtualmic'").State -ne 'Running'){throw 'Signed microphone driver or Secure Boot is unhealthy'}
  $migration=Get-Content "$Backup\migration-result.json" -Raw|ConvertFrom-Json
  $migration.sha256=$hash
  $migration|Add-Member -NotePropertyName current_pairing_baseline -NotePropertyValue "$snapshot\config\sunshine_state.json" -Force
  $migration|ConvertTo-Json -Depth 8|Set-Content "$Backup\migration-result.json" -Encoding UTF8
  @{serverReady=$true;clientsPreserved=$clients;sha256=$hash;elapsedSeconds=[Math]::Round($timer.Elapsed.TotalSeconds,1);secureBoot=$true;pickerInstalled=$true}
}catch {
  Stop-Service SunshineService -ErrorAction SilentlyContinue
  Copy-Item "$snapshot\sunshine.exe" "$Installation\sunshine.exe" -Force
  foreach($item in Get-ChildItem -LiteralPath "$snapshot\web" -Force){Copy-Item -LiteralPath $item.FullName -Destination "$Installation\assets\web" -Recurse -Force}
  if($hadPicker){Copy-Item "$snapshot\moonlight-file-picker.exe" "$Installation\tools\moonlight-file-picker.exe" -Force}
  else{Remove-Item -LiteralPath "$Installation\tools\moonlight-file-picker.exe" -Force -ErrorAction SilentlyContinue}
  Copy-Item "$snapshot\migration-result.json" "$Backup\migration-result.json" -Force
  Start-Service SunshineService
  throw
}
