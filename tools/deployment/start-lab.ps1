param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script=Join-Path $repo 'tools\vm_session_controller.ps1'
$p=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$script+'"'),'-Elevated','-PrepareOnly','-SignedDriverOnly')
@{controllerPid=$p.Id;hostInstallationUnchanged=$true}
