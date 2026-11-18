param([switch]$Elevated)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worktrees=Split-Path -Parent $repo
$resultPath=Join-Path $worktrees 'microphone-speech\vigem-installed-result.json'
if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  if($Elevated){throw 'Elevation was not granted'}
  $child=Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSCommandPath+'"'),'-Elevated')
  if(Test-Path -LiteralPath $resultPath){Get-Content -LiteralPath $resultPath -Raw}
  exit $child.ExitCode
}
. "$PSScriptRoot\migration-common.ps1"
$installation='C:\Program Files\MoonlightMic'
Assert-Installation $installation
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worktrees=Split-Path -Parent $repo
trap {
  @{vigemRunning=$false;error=$_.Exception.Message}|ConvertTo-Json|Set-Content -LiteralPath $resultPath -Encoding UTF8
  exit 1
}
$installer=Join-Path $worktrees 'microphone-deps\vigem\ViGEmBus_1.22.0_x64_x86_arm64.exe'
if((Get-FileHash -LiteralPath $installer).Hash -ne '89220A7865076B342892F98865F3499FB7C4CFD673159E89D352C360FD014C6A'){throw 'Installer checksum mismatch'}
$signature=Get-AuthenticodeSignature -LiteralPath $installer
if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Nefarius'){throw 'Installer signature is invalid'}
if(!(Confirm-SecureBootUEFI)){throw 'Secure Boot must remain enabled'}
$backup=Join-Path $worktrees ('apollo-deployment\vigem-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $backup|Out-Null
Copy-Item -LiteralPath "$installation\config" -Destination "$backup\config" -Recurse
$driver=Get-CimInstance Win32_SystemDriver -Filter "Name='ViGEmBus'"
$exitCode=0
if(!$driver) {
  $setup=Start-Process -FilePath $installer -WindowStyle Hidden -Wait -PassThru -ArgumentList @('/exenoui','/qn','/norestart')
  $exitCode=$setup.ExitCode
  if($exitCode -notin @(0,3010)){throw "ViGEm installer failed: $exitCode"}
}
$deadline=[Diagnostics.Stopwatch]::StartNew()
do {
  $driver=Get-CimInstance Win32_SystemDriver -Filter "Name='ViGEmBus'"
  if($driver.State -eq 'Running'){break}
  Start-Sleep -Milliseconds 500
}while($deadline.Elapsed.TotalSeconds -lt 45)
if($driver.State -ne 'Running'){throw 'ViGEm installed but cannot start without a Windows restart'}
$service=Get-CimInstance Win32_Service -Filter "Name='SunshineService'"
if($service.PathName -notlike ('*'+$installation+'\tools\sunshinesvc.exe*')){throw 'Unexpected streaming service path'}
Restart-Service SunshineService
$ready=$false;$deadline.Restart()
do {
  $xml=(& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF') -join "`n"
  if($LASTEXITCODE -eq 0 -and $xml -match '<ApolloMicrophone>1</ApolloMicrophone>'){$ready=$true;break}
  Start-Sleep -Milliseconds 500
}while($deadline.Elapsed.TotalSeconds -lt 90)
if(!$ready){throw 'Vibeshine did not become ready after the driver installation'}
$count=Assert-Pairings "$backup\config\sunshine_state.json" "$installation\config\sunshine_state.json" -AllowAdditional
$devices=@(Get-PnpDevice -PresentOnly|Where-Object {$_.FriendlyName -match 'Virtual Gamepad Emulation Bus'})
if(!$devices.Count -or @($devices|Where-Object Status -ne 'OK').Count){throw 'ViGEm device is not healthy'}
$result=@{vigemRunning=$true;devices=@($devices|Select-Object FriendlyName,Status);secureBoot=[bool](Confirm-SecureBootUEFI);clientsPreserved=$count;serverReady=$ready;installerExit=$exitCode}
$result|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $worktrees 'microphone-speech\vigem-installed-result.json') -Encoding UTF8
$result|ConvertTo-Json -Depth 5
