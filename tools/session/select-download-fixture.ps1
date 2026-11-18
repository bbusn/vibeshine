$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable guest only'}
$script='C:\ApolloMicrophoneTest\select-download-dialog.ps1'
@'
$ErrorActionPreference='Stop'
try {
  Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
  $process=@(Get-Process moonlight-file-picker|Where-Object Path -eq 'C:\ApolloMicrophoneTest\apollo\tools\moonlight-file-picker.exe')
  if($process.Count -ne 1){throw 'Exactly one owned picker must be running'}
  $deadline=(Get-Date).AddSeconds(20)
  do{
    $process[0].Refresh()
    $window=[Windows.Automation.AutomationElement]::FromHandle($process[0].MainWindowHandle)
    if($window){break};Start-Sleep -Milliseconds 200
  }while((Get-Date) -lt $deadline)
  if(!$window){throw 'Owned picker window not found'}
  Add-Type -TypeDefinition @"
using System;using System.Text;using System.Runtime.InteropServices;
public static class PickerControls {
public delegate bool Visitor(IntPtr window,IntPtr data);
[DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr window,Visitor visit,IntPtr data);
[DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr window);
[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr window,StringBuilder value,int max);
[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr window,uint message,IntPtr wparam,string text);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window,uint message,IntPtr wparam,IntPtr lparam);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window,int command);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window,out uint process);
[DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
[DllImport("user32.dll")] public static extern bool AttachThreadInput(uint first,uint second,bool attach);
[DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr window);
public static void Focus(IntPtr window) {
 uint unused;uint foreground=GetWindowThreadProcessId(GetForegroundWindow(),out unused);uint target=GetWindowThreadProcessId(window,out unused);uint self=GetCurrentThreadId();
 bool first=foreground!=0 && foreground!=self && AttachThreadInput(self,foreground,true);
 bool second=target!=0 && target!=self && target!=foreground && AttachThreadInput(self,target,true);
 try {ShowWindow(window,9);BringWindowToTop(window);SetForegroundWindow(window);} finally {if(second)AttachThreadInput(self,target,false);if(first)AttachThreadInput(self,foreground,false);}
}
}
"@
  $native=New-Object 'System.Collections.Generic.List[IntPtr]'
  $visit=[PickerControls+Visitor]{param($handle,$data) if([PickerControls]::GetDlgCtrlID($handle) -eq 1148){$native.Add($handle)};return $true}
  [PickerControls]::EnumChildWindows($process[0].MainWindowHandle,$visit,[IntPtr]::Zero)|Out-Null
  if($native.Count -eq 1) {
    [PickerControls]::SendMessage($native[0],12,[IntPtr]::Zero,'C:\ApolloMicrophoneTest\Fichier été — test.bin')|Out-Null
    [PickerControls]::PostMessage($process[0].MainWindowHandle,273,[IntPtr]1,[IntPtr]::Zero)|Out-Null
    'selected-native'|Set-Content 'C:\ApolloMicrophoneTest\picker-test-result.txt';exit 0
  }
  $condition=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Edit)
  $edits=$window.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)
  $filename=$null
  foreach($edit in $edits){if($edit.Current.AutomationId -eq '1148'){$filename=$edit;break}}
  if(!$filename) {
    $filenameHost=$window.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'FileNameControlHost')))
    if($filenameHost){$filename=$filenameHost}
  }
  if(!$filename) {
    Add-Type -AssemblyName System.Windows.Forms
    $foregroundProcess=0
    for($attempt=0;$attempt -lt 30;$attempt++) {
      [PickerControls]::Focus($process[0].MainWindowHandle)
      Start-Sleep -Milliseconds 100
      [PickerControls]::GetWindowThreadProcessId([PickerControls]::GetForegroundWindow(),[ref]$foregroundProcess)|Out-Null
      if($foregroundProcess -eq $process[0].Id){break}
    }
    if($foregroundProcess -ne $process[0].Id){throw ('Owned picker did not receive foreground focus: actual='+$foregroundProcess+' expected='+$process[0].Id+' session='+[Diagnostics.Process]::GetCurrentProcess().SessionId)}
    [Windows.Forms.SendKeys]::SendWait('%n')
    [Windows.Forms.SendKeys]::SendWait('^a')
    [Windows.Forms.SendKeys]::SendWait('C:\ApolloMicrophoneTest\Fichier été — test.bin')
    [Windows.Forms.SendKeys]::SendWait('{ENTER}')
    if($process[0].WaitForExit(5000)) {'selected-keyboard'|Set-Content 'C:\ApolloMicrophoneTest\picker-test-result.txt';exit 0}
    Add-Type -AssemblyName System.Drawing
    Add-Type -TypeDefinition @"
using System;using System.Runtime.InteropServices;
public static class PickerImage {
[StructLayout(LayoutKind.Sequential)] public struct Rect {public int L,T,R,B;}
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window,out Rect rect);
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window,IntPtr dc,uint flags);
}
"@
    $rect=New-Object PickerImage+Rect
    [PickerImage]::GetWindowRect($process[0].MainWindowHandle,[ref]$rect)|Out-Null
    $bitmap=New-Object Drawing.Bitmap(($rect.R-$rect.L),($rect.B-$rect.T))
    $graphics=[Drawing.Graphics]::FromImage($bitmap);$dc=$graphics.GetHdc()
    try{[PickerImage]::PrintWindow($process[0].MainWindowHandle,$dc,2)|Out-Null}finally{$graphics.ReleaseHdc($dc);$graphics.Dispose()}
    $bitmap.Save('C:\ApolloMicrophoneTest\picker-debug.png',[Drawing.Imaging.ImageFormat]::Png);$bitmap.Dispose()
    $all=$window.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
    $details=@($all|Where-Object{$_.Current.ControlType -eq [Windows.Automation.ControlType]::ComboBox -or $_.Current.ControlType -eq [Windows.Automation.ControlType]::Edit}|ForEach-Object{'id='+$_.Current.AutomationId+' name='+$_.Current.Name}) -join '; '
    throw ('File name editor not found: '+$details)
  }
  $pattern=$filename.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
  $pattern.SetValue('C:\ApolloMicrophoneTest\Fichier été — test.bin')
  $ok=$window.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'1')))
  if(!$ok){throw 'Open action not found'}
  ($ok.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke()
  'selected'|Set-Content 'C:\ApolloMicrophoneTest\picker-test-result.txt'
}catch{$_|Out-String|Set-Content 'C:\ApolloMicrophoneTest\picker-test-result.txt';exit 1}
'@|Set-Content $script -Encoding UTF8
$task='MoonlightMenuSelectFixture'
$resultPath='C:\ApolloMicrophoneTest\picker-test-result.txt'
Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue
try{
  $action=New-ScheduledTaskAction -Execute powershell.exe -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+$script+'"')
  $principal=New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\ApolloLab" -LogonType Interactive -RunLevel Highest
  Register-ScheduledTask -TaskName $task -Action $action -Principal $principal -Force|Out-Null
  Start-ScheduledTask -TaskName $task
  $timer=[Diagnostics.Stopwatch]::StartNew()
  while(!(Test-Path -LiteralPath $resultPath) -and $timer.Elapsed.TotalSeconds -lt 35){Start-Sleep -Milliseconds 200}
  if(!(Test-Path -LiteralPath $resultPath)){throw 'Picker selection test timed out'}
  $result=[IO.File]::ReadAllText($resultPath)
  if($result -notmatch '^selected'){throw $result}
  $result
}finally{Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue}
