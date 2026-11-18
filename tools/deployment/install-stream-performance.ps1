param([switch]$Elevated)
# Installs the stream performance build on this PC: the server binary, its web
# interface, and the display/pacing settings it is meant to run with. Paired
# clients, the TLS identity and every other setting are left exactly as they
# are. One permission is added: a client that may already download files from
# this PC may also send files to its Downloads folder, the feature this build
# introduces; it can be withdrawn per client on the web interface's Devices page.
#
# The PC is reachable only through this server, so the previous binary and
# configuration are kept beside the installation and a watchdog restores them
# by itself if streaming does not work afterwards (stream-rollback-watchdog.ps1).
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worktrees=Split-Path -Parent $repo
$resultPath=Join-Path $worktrees 'microphone-speech\stream-performance-install-result.json'
if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if($Elevated){throw 'Windows elevation was not granted'}
    Remove-Item $resultPath -Force -ErrorAction SilentlyContinue
    $child=Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSCommandPath+'"'),'-Elevated')
    if(Test-Path $resultPath){Get-Content $resultPath -Raw -Encoding UTF8}
    exit $child.ExitCode
}
. "$PSScriptRoot\migration-common.ps1"
$installation='C:\Program Files\MoonlightMic'
$task='VibeshineStreamUpdateWatchdog'

# Settings this build is meant to run with. Everything else is left untouched.
#   dd_resolution_option / dd_refresh_rate_option: the virtual display follows the
#     resolution and frame rate each client asks for, instead of a fixed 1080p60
#     that capped every stream at 60 FPS and upscaled larger ones.
#   host_adaptive_pacing: frames are spread over time instead of sent as one burst.
$settings=[ordered]@{
    dd_resolution_option='auto'
    dd_refresh_rate_option='auto'
    host_adaptive_pacing='true'
}

function Set-ConfigValue([string]$text,[string]$key,[string]$value) {
    # Stop before the line ending so a CRLF file keeps its line endings.
    $pattern="(?m)^[ \t]*$([regex]::Escape($key))[ \t]*=[^\r\n]*"
    if([regex]::IsMatch($text,$pattern)) {
        return [regex]::Replace($text,$pattern,"$key = $value")
    }
    return $text.TrimEnd("`r","`n")+"`r`n$key = $value`r`n"
}

try {
    Assert-Installation $installation
    $manifest=Get-Content "$worktrees\microphone-speech\stream-performance-build.json" -Raw -Encoding UTF8|ConvertFrom-Json
    $candidate="$repo\build\microphone-release\sunshine.exe"
    $candidateHash=(Get-FileHash $candidate).Hash
    if($candidateHash -ne $manifest.serverSha256){throw 'The server build changed since it was recorded for installation'}
    $installedHash=(Get-FileHash "$installation\sunshine.exe").Hash
    if($installedHash -ne $manifest.previousServerSha256){throw 'The installed server changed; review before replacing it'}
    if(!(Confirm-SecureBootUEFI)){throw 'Secure Boot must remain enabled'}
    if((Get-Service SunshineService).Status -ne 'Running'){throw 'The existing streaming service must be running'}
    if(Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue){throw 'A previous update is still under watch; let it commit or roll back first'}
    foreach($helper in @('migration-common.ps1','stream-rollback-watchdog.ps1')){if(!(Test-Path "$PSScriptRoot\$helper")){throw "Missing $helper"}}

    $backupRoot="$worktrees\apollo-deployment\backup-20261104-082746"
    $snapshot=Join-Path $backupRoot ('stream-performance-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Path $snapshot|Out-Null
    Copy-Item "$installation\sunshine.exe" "$snapshot\sunshine.exe"
    Copy-Item "$installation\config\sunshine.conf" "$snapshot\sunshine.conf"
    Copy-Item "$installation\assets\web" "$snapshot\web" -Recurse
    Copy-Item "$backupRoot\migration-result.json" "$snapshot\migration-result.json"
    $webBuild="$repo\build\microphone-release\assets\web"
    if(!(Test-Path "$webBuild\index.html")){throw 'The web interface build is missing'}

    # The watchdog restores from a copy inside the installation: administrators
    # only, and independent of this workspace still being where it is today.
    $safety=Join-Path $installation 'rollback'
    Remove-Item $safety -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $safety|Out-Null
    Copy-Item "$installation\sunshine.exe" "$safety\sunshine.exe"
    Copy-Item "$installation\config\sunshine.conf" "$safety\sunshine.conf"
    Copy-Item "$installation\assets\web" "$safety\web" -Recurse
    Copy-Item "$PSScriptRoot\stream-rollback-watchdog.ps1" "$safety\stream-rollback-watchdog.ps1"

    $before=[IO.File]::ReadAllText("$installation\config\sunshine.conf")
    $after=$before
    foreach($key in $settings.Keys){$after=Set-ConfigValue $after $key $settings[$key]}
} catch {
    @{installed=$false;rolledBack=$false;error=$_.Exception.Message}|ConvertTo-Json|Set-Content $resultPath -Encoding UTF8
    throw
}

$replaced=$false
# Clients given the permission to send files by this run.
$granted=@()
$fileDownload=0x80000
$fileUpload=0x40000
try {
    Stop-Service SunshineService
    $deadline=(Get-Date).AddSeconds(30)
    while(@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq "$installation\sunshine.exe").Count -and (Get-Date) -lt $deadline){Start-Sleep -Milliseconds 200}
    if(@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq "$installation\sunshine.exe").Count){throw 'The existing server did not stop'}
    Copy-Item "$installation\config\sunshine_state.json" "$snapshot\sunshine_state.json"
    $statePath="$installation\config\sunshine_state.json"
    $state=Get-Content $statePath -Raw -Encoding UTF8|ConvertFrom-Json
    foreach($client in @($state.root.named_devices)) {
        if($null -ne $client.perm -and ([uint32]$client.perm -band $fileDownload) -and !([uint32]$client.perm -band $fileUpload)) {
            $client.perm=[uint32]$client.perm -bor $fileUpload
            $granted+=@([string]$client.uuid)
        }
    }
    $expected=$state|ConvertTo-Json -Depth 64
    [IO.File]::WriteAllText("$snapshot\expected-state.json",$expected,[Text.UTF8Encoding]::new($false))
    $tls=@{}
    foreach($name in @('cacert.pem','cakey.pem')){$tls[$name]=(Get-FileHash "$installation\config\credentials\$name").Hash}
    $replaced=$true
    if($granted.Count) {
        [IO.File]::WriteAllText("$statePath.upload.tmp",$expected,[Text.UTF8Encoding]::new($false))
        [IO.File]::Replace("$statePath.upload.tmp",$statePath,"$snapshot\state-before-upload-grant.json")
    }
    Copy-Item $candidate "$installation\sunshine.exe" -Force
    foreach($item in Get-ChildItem -LiteralPath $webBuild -Force){Copy-Item -LiteralPath $item.FullName -Destination "$installation\assets\web" -Recurse -Force}
    [IO.File]::WriteAllText("$installation\config\sunshine.conf",$after,[Text.UTF8Encoding]::new($false))
    # The watchdog judges every connection made to the new server, including one
    # that arrives before this script has finished its own checks.
    $serviceStartUtc=[DateTime]::UtcNow.AddSeconds(-1).ToString('o')
    Start-Service SunshineService
    $ready=$false
    $deadline=(Get-Date).AddSeconds(90)
    do {
        $xml=(& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF') -join "`n"
        if($LASTEXITCODE -eq 0 -and $xml -match '<RuntimeBitrateControl>1</RuntimeBitrateControl>'){$ready=$true;break}
        Start-Sleep -Milliseconds 500
    }while((Get-Date) -lt $deadline)
    if(!$ready){throw 'The new server did not become ready'}
    $count=Assert-Pairings "$snapshot\expected-state.json" "$installation\config\sunshine_state.json" -AllowAdditional
    foreach($name in @('cacert.pem','cakey.pem')){if((Get-FileHash "$installation\config\credentials\$name").Hash -ne $tls[$name]){throw 'TLS identity changed'}}
    if((Get-FileHash "$installation\sunshine.exe").Hash -ne $manifest.serverSha256){throw 'Installed binary does not match the recorded build'}

    # From here the server answers. Whether a stream works is for the watchdog to
    # judge from real connections; arm it before reporting success.
    @{armedUtc=$serviceStartUtc;newSha256=$manifest.serverSha256;previousSha256=$installedHash}|ConvertTo-Json|Set-Content "$safety\armed.json" -Encoding UTF8
    $action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+$safety+'\stream-rollback-watchdog.ps1" -Installation "'+$installation+'"')
    $triggers=@((New-ScheduledTaskTrigger -AtStartup))
    $principal=New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $options=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $task -Action $action -Trigger $triggers -Principal $principal -Settings $options -Force|Out-Null
    Start-ScheduledTask -TaskName $task

    $migration=Get-Content "$backupRoot\migration-result.json" -Raw -Encoding UTF8|ConvertFrom-Json
    $migration.sha256=$manifest.serverSha256
    $migration|ConvertTo-Json -Depth 16|Set-Content "$backupRoot\migration-result.json" -Encoding UTF8
    @{installed=$true;serverSha256=$manifest.serverSha256;previousServerSha256=$installedHash;clientsPreserved=$count
      pairingsPermissionsAndTlsPreserved=$true;fileSendingGrantedToClients=$granted.Count;webInterfaceUpdated=$true
      secureBoot=[bool](Confirm-SecureBootUEFI);snapshot=$snapshot
      settingsApplied=$settings;watchdog=(Get-ScheduledTask -TaskName $task).State.ToString()}|ConvertTo-Json -Depth 4|Set-Content $resultPath -Encoding UTF8
} catch {
    $failure=$_.Exception.Message
    if($replaced){
        Stop-Service SunshineService -ErrorAction SilentlyContinue
        Copy-Item "$snapshot\sunshine.exe" "$installation\sunshine.exe" -Force
        Copy-Item "$snapshot\sunshine.conf" "$installation\config\sunshine.conf" -Force
        foreach($item in Get-ChildItem -LiteralPath "$snapshot\web" -Force){Copy-Item -LiteralPath $item.FullName -Destination "$installation\assets\web" -Recurse -Force}
        if($granted.Count) {
            # Withdraw only what this run granted; a client paired in the meantime is kept.
            $latest=Get-Content "$installation\config\sunshine_state.json" -Raw -Encoding UTF8|ConvertFrom-Json
            foreach($client in @($latest.root.named_devices)) {
                if($client.uuid -in $granted){$client.perm=[uint32]$client.perm -band [uint32]4294705151}
            }
            [IO.File]::WriteAllText("$installation\config\sunshine_state.json",($latest|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
        }
        Copy-Item "$snapshot\migration-result.json" "$backupRoot\migration-result.json" -Force
    }
    Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
    Start-Service SunshineService
    @{installed=$false;rolledBack=$replaced;error=$failure}|ConvertTo-Json|Set-Content $resultPath -Encoding UTF8
    throw
}
