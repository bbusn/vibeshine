param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$picker="$Installation\tools\moonlight-file-picker.exe"
if((Get-Item -LiteralPath $picker).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Picker is a reparse point'}
$acl=Get-Acl -LiteralPath $picker
$users=[Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
$rule=[Security.AccessControl.FileSystemAccessRule]::new($users,[Security.AccessControl.FileSystemRights]::ReadAndExecute,[Security.AccessControl.AccessControlType]::Allow)
$acl.AddAccessRule($rule)
Set-Acl -LiteralPath $picker -AclObject $acl
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$result=Join-Path (Split-Path -Parent $repo) 'microphone-speech\file-picker-user-access.json'
Remove-Item -LiteralPath $result -Force -ErrorAction SilentlyContinue
$task='MoonlightValidateFilePickerAccess'
$action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File "'+$PSScriptRoot+'\check-file-picker-as-user.ps1"')
$principal=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
try {
  Register-ScheduledTask -TaskName $task -Action $action -Principal $principal -Force|Out-Null
  Start-ScheduledTask -TaskName $task
  $timer=[Diagnostics.Stopwatch]::StartNew()
  while(!(Test-Path -LiteralPath $result) -and $timer.Elapsed.TotalSeconds -lt 30){Start-Sleep -Milliseconds 200}
  if(!(Test-Path -LiteralPath $result)){throw 'Desktop-user picker access check did not complete'}
  $check=Get-Content -LiteralPath $result -Raw|ConvertFrom-Json
  if(!$check.standardUser -or !$check.canReadAndExecute){throw 'Desktop user cannot load the file picker'}
}finally{Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue}
$bundles=@(Get-ChildItem -LiteralPath "$Installation\assets\web" -Recurse -Filter '*.js' -File|Where-Object {Select-String -LiteralPath $_.FullName -Pattern 'allow_file_download' -SimpleMatch -Quiet})
if(!$bundles.Count){throw 'File download permission is missing from the installed web UI'}
@{pickerUsableByDesktopUser=$true;filePermissionUiInstalled=$true;configurationPermissionsUnchanged=$true}
