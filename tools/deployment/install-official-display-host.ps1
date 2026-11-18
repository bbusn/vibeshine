param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$source=Join-Path $repo 'build\official-display-driver'
$target=Join-Path $Installation 'drivers\sunshine'
$signature=Get-AuthenticodeSignature "$source\SunshineVirtualDisplayDriver.cat"
if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike 'CN=SignPath Foundation,*'){throw 'Official driver signature is invalid'}
New-Item -ItemType Directory -Path $target -Force|Out-Null
foreach($item in Get-ChildItem -LiteralPath $source -Force){Copy-Item -LiteralPath $item.FullName -Destination $target -Recurse -Force}
Copy-Item -LiteralPath "$PSScriptRoot\install-official-display-task.ps1" -Destination "$Installation\tools\install-official-display-once.ps1" -Force
$name='VibeshineOfficialDisplayInstall'
if(Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue){throw 'Display installation task already exists'}
Remove-Item "$target\local-install-result.json" -ErrorAction SilentlyContinue
$action=New-ScheduledTaskAction -Execute powershell.exe -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+$Installation+'\tools\install-official-display-once.ps1"')
$principal=New-ScheduledTaskPrincipal -UserId SYSTEM -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName $name -Action $action -Principal $principal|Out-Null
try{
  Start-ScheduledTask -TaskName $name
  $until=(Get-Date).AddSeconds(180)
  while(!(Test-Path "$target\local-install-result.json") -and (Get-Date) -lt $until){Start-Sleep -Milliseconds 250}
  if(!(Test-Path "$target\local-install-result.json")){throw 'Official display installation timed out'}
  $result=Get-Content "$target\local-install-result.json" -Raw|ConvertFrom-Json
  if(!$result.ok){throw $result.error}
  $result
}finally{
  Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
  Unregister-ScheduledTask -TaskName $name -Confirm:$false
}
