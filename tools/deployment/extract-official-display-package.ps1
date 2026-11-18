param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$root=Join-Path (Split-Path -Parent $repo) 'microphone-deps\vibeshine-official'
$exe=Join-Path $root 'VibeshineSetup-v2.0.6.exe'
$signature=Get-AuthenticodeSignature -LiteralPath $exe
if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike 'CN=SignPath Foundation,*'){throw 'Official installer signature is invalid'}
$assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
$payload=$assembly.GetManifestResourceStream('Payload.msi')
if(!$payload){throw 'Official installer MSI resource missing'}
$msi=Join-Path $root 'Vibeshine-official.msi'
$output=[IO.File]::Create($msi)
try{$payload.CopyTo($output)}finally{$output.Dispose();$payload.Dispose()}
$signature=Get-AuthenticodeSignature -LiteralPath $msi
if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike 'CN=SignPath Foundation,*'){throw 'Official MSI signature is invalid'}
# Administrative extraction must contain only standard file-extraction actions.
$installer=New-Object -ComObject WindowsInstaller.Installer
$database=$installer.OpenDatabase($msi,0)
$view=$database.OpenView('SELECT `Action` FROM `AdminExecuteSequence`')
$view.Execute()
$allowed=@('CostInitialize','FileCost','CostFinalize','InstallValidate','InstallInitialize','InstallAdminPackage','InstallFiles','InstallFinalize','LaunchConditions')
while($record=$view.Fetch()){if($record.StringData(1) -notin $allowed){throw 'MSI administrative extraction has an unexpected custom action'}}
$view.Close()
$destination=Join-Path $root 'extracted'
New-Item -ItemType Directory -Path $destination -Force|Out-Null
$process=Start-Process msiexec.exe -WindowStyle Hidden -PassThru -Wait -ArgumentList @('/a',('"'+$msi+'"'),('TARGETDIR="'+$destination+'"'),'/qn','/norestart','/l*v',('"'+$root+'\extraction.log"'))
if($process.ExitCode -ne 0){throw "MSI administrative extraction failed: $($process.ExitCode)"}
$catalogs=@(Get-ChildItem -LiteralPath $destination -Recurse -Filter SunshineVirtualDisplayDriver.cat)
if($catalogs.Count -ne 1){throw 'Expected one official display catalog'}
$signature=Get-AuthenticodeSignature -LiteralPath $catalogs[0].FullName
if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike 'CN=SignPath Foundation,*'){throw 'Official display catalog signature is invalid'}
$target=Join-Path $repo 'build\official-display-driver'
New-Item -ItemType Directory -Path $target -Force|Out-Null
foreach($item in Get-ChildItem -LiteralPath $catalogs[0].Directory.FullName -Force){Copy-Item -LiteralPath $item.FullName -Destination $target -Recurse -Force}
@{officialDisplayPackageExtracted=$true;catalogSigner=$signature.SignerCertificate.Subject;directory=$target;secureBoot=[bool](Confirm-SecureBootUEFI)}
