$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$result=Join-Path (Split-Path -Parent $repo) 'microphone-speech\file-picker-user-access.json'
$check=@{standardUser=$false;canReadAndExecute=$false}
try {
  $check.standardUser=-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  if(!$check.standardUser){throw 'Expected standard interactive user'}
  Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PickerFileAccess {
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern IntPtr CreateFile(string path,uint access,uint sharing,IntPtr security,uint creation,uint flags,IntPtr template);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
  public static bool Check() {
    IntPtr file=CreateFile(@"C:\Program Files\MoonlightMic\tools\moonlight-file-picker.exe",0xA0000000,1|4,IntPtr.Zero,3,0,IntPtr.Zero);
    if(file==new IntPtr(-1))throw new System.ComponentModel.Win32Exception();
    CloseHandle(file);return true;
  }
}
'@
  $check.canReadAndExecute=[PickerFileAccess]::Check()
}catch{$check.error=$_.Exception.Message}
$check|ConvertTo-Json -Compress|Set-Content -LiteralPath $result -Encoding UTF8
