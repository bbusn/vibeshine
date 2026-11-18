$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$root='C:\ApolloMicrophoneTest'
$script="$root\run-input-fixture.ps1"
$state="$root\input-fixture-state.json"
Stop-ScheduledTask -TaskName MoonlightShortcutFixture -ErrorAction SilentlyContinue
@'
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing,System.Web.Extensions
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing,System.Web.Extensions -TypeDefinition @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Web.Script.Serialization;
using System.Windows.Forms;
public class ShortcutBox : TextBox {
  protected override void WndProc(ref Message m) {if(m.Msg==0x7B)return; base.WndProc(ref m);}
}
public class ShortcutFixture : Form, IMessageFilter {
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
  [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  const string Root=@"C:\ApolloMicrophoneTest\";
  readonly JavaScriptSerializer json=new JavaScriptSerializer();
  readonly ShortcutBox edit=new ShortcutBox();
  readonly List<object> events=new List<object>();
  readonly Timer timer=new Timer();
  string command="";long rightDown,rightUp,leftDown,leftUp;int revision;
  public ShortcutFixture() {
    Text="Moonlight Shortcut Lab";FormBorderStyle=FormBorderStyle.None;Bounds=Screen.PrimaryScreen.Bounds;TopMost=true;
    edit.Multiline=true;edit.AcceptsTab=true;edit.AcceptsReturn=true;edit.Dock=DockStyle.Fill;edit.Font=new Font("Segoe UI",22);
    Controls.Add(edit);edit.TextChanged+=(s,e)=>revision++;
    Application.AddMessageFilter(this);
    timer.Interval=80;timer.Tick+=(s,e)=>Tick();timer.Start();
    Shown+=(s,e)=>{Activate();edit.Focus();SetForegroundWindow(Handle);Tick();};
  }
  int Modifiers() {return (GetAsyncKeyState(0x11)<0?1:0)|(GetAsyncKeyState(0x10)<0?2:0)|(GetAsyncKeyState(0x12)<0?4:0);}
  public bool PreFilterMessage(ref Message m) {
    if(m.HWnd!=edit.Handle && m.HWnd!=Handle)return false;
    switch(m.Msg) {
      case 0x204:rightDown++;break;case 0x205:rightUp++;break;
      case 0x201:leftDown++;break;case 0x202:leftUp++;break;
    }
    if((m.Msg>=0x100 && m.Msg<=0x109)||(m.Msg>=0x201 && m.Msg<=0x205)) {
      events.Add(new {message=m.Msg,value=m.WParam.ToInt64(),mods=Modifiers()});
      if(events.Count>512)events.RemoveAt(0);
    }
    return false;
  }
  void Tick() {
    try {
      var path=Root+"input-fixture-command.json";
      if(File.Exists(path)) {
        var next=json.Deserialize<Dictionary<string,object>>(File.ReadAllText(path));
        string id=Convert.ToString(next["id"]);
        if(id!=command) {
          command=id;edit.Clear();events.Clear();rightDown=rightUp=leftDown=leftUp=0;revision=0;
          Activate();edit.Focus();SetForegroundWindow(Handle);
        }
      }
      var value=new {command=command,text=edit.Text,revision=revision,rightDown=rightDown,rightUp=rightUp,leftDown=leftDown,leftUp=leftUp,mods=Modifiers(),active=GetForegroundWindow()==Handle,screenWidth=Screen.PrimaryScreen.Bounds.Width,screenHeight=Screen.PrimaryScreen.Bounds.Height,events=events.ToArray()};
      File.WriteAllText(Root+"input-fixture-state.tmp",json.Serialize(value),new System.Text.UTF8Encoding(false));
      if(File.Exists(Root+"input-fixture-state.json"))File.Replace(Root+"input-fixture-state.tmp",Root+"input-fixture-state.json",null);
      else File.Move(Root+"input-fixture-state.tmp",Root+"input-fixture-state.json");
    }catch(IOException){}catch(UnauthorizedAccessException){}
  }
  [STAThread] public static void Run() {Application.EnableVisualStyles();Application.Run(new ShortcutFixture());}
}
"@
[ShortcutFixture]::Run()
'@|Set-Content -LiteralPath $script -Encoding UTF8
Remove-Item -LiteralPath $state -Force -ErrorAction SilentlyContinue
$action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-WindowStyle Hidden -STA -NoProfile -ExecutionPolicy Bypass -File "'+$script+'"')
$principal=New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\ApolloLab" -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName MoonlightShortcutFixture -Action $action -Principal $principal -Force|Out-Null
Start-ScheduledTask -TaskName MoonlightShortcutFixture
$timer=[Diagnostics.Stopwatch]::StartNew()
while(!(Test-Path -LiteralPath $state) -and $timer.Elapsed.TotalSeconds -lt 30){Start-Sleep -Milliseconds 200}
if(!(Test-Path -LiteralPath $state)){throw 'The interactive input receiver did not start'}
for($attempt=0;$attempt -lt 30;$attempt++) {
  try {Get-Content -LiteralPath $state -Raw -Encoding UTF8|ConvertFrom-Json;return}
  catch {if($attempt -eq 29){throw};Start-Sleep -Milliseconds 20}
}
