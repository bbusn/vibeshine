param([switch]$Elevated)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worktrees=Split-Path -Parent $repo
$resultPath=Join-Path $worktrees 'microphone-speech\clipboard-access-install-result.json'
if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if($Elevated){throw 'Windows elevation was not granted'}
    $child=Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSCommandPath+'"'),'-Elevated')
    if(Test-Path $resultPath){Get-Content $resultPath -Raw -Encoding UTF8}
    exit $child.ExitCode
}
. "$PSScriptRoot\migration-common.ps1"
$installation='C:\Program Files\MoonlightMic'
Assert-Installation $installation
$manifest=Get-Content "$worktrees\microphone-speech\clipboard-access-fix-build.json" -Raw -Encoding UTF8|ConvertFrom-Json
if(!$manifest.vmNativePassed -or !$manifest.androidClipboardPassed){throw 'VM and Android clipboard evidence is required'}
$candidate="$repo\build\microphone-release\sunshine.exe"
if((Get-FileHash $candidate).Hash -ne $manifest.serverSha256){throw 'The tested server build changed'}
if((Get-FileHash "$installation\sunshine.exe").Hash -ne $manifest.previousServerSha256){throw 'The installed server changed; review before replacing it'}
if(!(Confirm-SecureBootUEFI)){throw 'Secure Boot must remain enabled'}
if((Get-Service SunshineService).Status -ne 'Running'){throw 'The existing streaming service must be running'}
$backupRoot="$worktrees\apollo-deployment\backup-20261104-082746"
$snapshot=Join-Path $backupRoot ('clipboard-access-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $snapshot|Out-Null
Copy-Item "$installation\sunshine.exe" "$snapshot\sunshine.exe"
Copy-Item "$backupRoot\migration-result.json" "$snapshot\migration-result.json"
$replaced=$false
try {
    Stop-Service SunshineService
    $deadline=(Get-Date).AddSeconds(30)
    while(@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq "$installation\sunshine.exe").Count -and (Get-Date) -lt $deadline){Start-Sleep -Milliseconds 200}
    if(@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq "$installation\sunshine.exe").Count){throw 'The existing server did not stop'}
    Copy-Item "$installation\config\sunshine_state.json" "$snapshot\sunshine_state.json"
    $tls=@{}
    foreach($name in @('cacert.pem','cakey.pem')){$tls[$name]=(Get-FileHash "$installation\config\credentials\$name").Hash}
    $replaced=$true
    Copy-Item $candidate "$installation\sunshine.exe" -Force
    Start-Service SunshineService
    $ready=$false
    $deadline=(Get-Date).AddSeconds(90)
    do {
        $xml=(& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF') -join "`n"
        if($LASTEXITCODE -eq 0 -and $xml -match '<RuntimeBitrate>1</RuntimeBitrate>'){$ready=$true;break}
        Start-Sleep -Milliseconds 500
    }while((Get-Date) -lt $deadline)
    if(!$ready){throw 'The corrected server did not become ready'}
    $count=Assert-Pairings "$snapshot\sunshine_state.json" "$installation\config\sunshine_state.json" -AllowAdditional
    foreach($name in @('cacert.pem','cakey.pem')){if((Get-FileHash "$installation\config\credentials\$name").Hash -ne $tls[$name]){throw 'TLS identity changed'}}
    if((Get-FileHash "$installation\sunshine.exe").Hash -ne $manifest.serverSha256){throw 'Installed binary does not match the tested build'}
    $migration=Get-Content "$backupRoot\migration-result.json" -Raw -Encoding UTF8|ConvertFrom-Json
    $migration.sha256=$manifest.serverSha256
    $migration|ConvertTo-Json -Depth 16|Set-Content "$backupRoot\migration-result.json" -Encoding UTF8
    @{installed=$true;serverSha256=$manifest.serverSha256;clientsPreserved=$count;pairingsPermissionsAndTlsPreserved=$true;secureBoot=[bool](Confirm-SecureBootUEFI);snapshot=$snapshot}|ConvertTo-Json|Set-Content $resultPath -Encoding UTF8
} catch {
    $failure=$_.Exception.Message
    if($replaced){
        Stop-Service SunshineService -ErrorAction SilentlyContinue
        Copy-Item "$snapshot\sunshine.exe" "$installation\sunshine.exe" -Force
        Copy-Item "$snapshot\migration-result.json" "$backupRoot\migration-result.json" -Force
    }
    Start-Service SunshineService
    @{installed=$false;rolledBack=$replaced;error=$failure}|ConvertTo-Json|Set-Content $resultPath -Encoding UTF8
    throw
}
