param([switch]$Elevated)
$ErrorActionPreference='Stop'
if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  if($Elevated){throw 'VM elevation was not granted'}
  $child=Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSCommandPath+'"'),'-Elevated')
  exit $child.ExitCode
}
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
& "$repo\tools\vm_session_controller.ps1" -Elevated -SignedDriverOnly -PrepareOnly
