# Starts the controller of the disposable test VM (tools\vm_session_controller.ps1)
# with the administrator rights Hyper-V needs, and returns at once: the
# controller then serves the test scripts until one of them asks it to stop
# (lab.py stop), which shuts the laboratory down. It deploys the current build of
# this repository into the VM only; the server installed on this PC is not touched.
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script=Join-Path $repo 'tools\vm_session_controller.ps1'
$running=@(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'"|Where-Object {$_.CommandLine -like '*vm_session_controller.ps1*'})
if($running.Count){throw 'A laboratory controller is already running'}
# Created through WMI so that it is nobody's child: whoever runs this script
# does not wait for the laboratory to end.
$command='powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+$script+'" -Elevated'
$created=Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{CommandLine=$command}
if($created.ReturnValue -ne 0){throw "The laboratory controller could not be started (code $($created.ReturnValue))"}
@{controllerPid=$created.ProcessId;hostInstallationUnchanged=$true}|ConvertTo-Json -Compress
