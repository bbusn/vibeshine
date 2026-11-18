$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned guest only'}
$picker='C:\ApolloMicrophoneTest\apollo\tools\moonlight-file-picker.exe'
$active=@(Get-Process -Name moonlight-file-picker -ErrorAction SilentlyContinue|Where-Object Path -eq $picker)
if($active.Count){throw 'A file chooser process remained after completing the transfer'}
@{filePickerProcesses=0;cleanupVerified=$true}
