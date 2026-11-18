param([switch]$Elevated)
$ErrorActionPreference='Stop'
if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  if($Elevated){throw 'Elevation not granted'}
  $process=Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSCommandPath+'"'),'-Elevated')
  exit $process.ExitCode
}
$repository=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worktrees=Split-Path -Parent $repository
$queue=Join-Path $worktrees 'apollo-deployment\control'
if(@(Get-ChildItem $queue -Filter '*.request.json').Count){throw 'Review pending maintenance requests before starting'}
$vm=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$repository+'\tools\vm_session_controller.ps1"'),'-Elevated','-SignedDriverOnly','-PrepareOnly') -RedirectStandardOutput "$queue\session-menu-vm.out.log" -RedirectStandardError "$queue\session-menu-vm.err.log"
try {& "$PSScriptRoot\maintenance-controller.ps1" -Elevated} finally {
  # The guest controller owns its shutdown and credential cleanup; send its existing stop operation.
  $vmQueue=Join-Path $worktrees 'microphone-vm\session-control'
  if(!$vm.HasExited) {
    $id=[DateTime]::UtcNow.Ticks.ToString()
    @{operation='stop'}|ConvertTo-Json|Set-Content "$vmQueue\$id.request.json" -Encoding UTF8
    $vm.WaitForExit(90000)|Out-Null
  }
}
