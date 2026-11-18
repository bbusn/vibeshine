$ErrorActionPreference='Stop'
$driver='C:\Program Files\MoonlightMic\drivers\sunshine'
$result=Join-Path $driver 'local-install-result.json'
try{
  if(!(Confirm-SecureBootUEFI)){throw 'Secure Boot must remain enabled'}
  $signature=Get-AuthenticodeSignature "$driver\SunshineVirtualDisplayDriver.cat"
  if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike 'CN=SignPath Foundation,*'){throw 'Production display catalog signature is invalid'}
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$driver\install.ps1" *> "$driver\local-install.log"
  if($LASTEXITCODE -ne 0){throw 'Official display installer failed'}
  $probe=& "$driver\virtualdisplay_probe.exe" --self-test-temp 1280 720 60 2>&1
  if($LASTEXITCODE -ne 0){throw ('Display creation self-test failed: '+($probe -join ' '))}
  @{ok=$true;secureBoot=$true;selfTest=$true}|ConvertTo-Json|Set-Content $result -Encoding UTF8
}catch{@{ok=$false;error=$_.Exception.Message}|ConvertTo-Json|Set-Content $result -Encoding UTF8;exit 1}
