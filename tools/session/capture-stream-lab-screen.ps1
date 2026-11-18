$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
# Saves what the guest's interactive desktop shows to C:\ApolloMicrophoneTest\screen.png,
# so a test can tell an idle screen from one that something is still drawing on.
$root='C:\ApolloMicrophoneTest'
@'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
$bitmap = New-Object Drawing.Bitmap $bounds.Width, $bounds.Height
$graphics = [Drawing.Graphics]::FromImage($bitmap)
$graphics.CopyFromScreen($bounds.Location, [Drawing.Point]::Empty, $bounds.Size)
$bitmap.Save('C:\ApolloMicrophoneTest\screen.png', [Drawing.Imaging.ImageFormat]::Png)
$graphics.Dispose(); $bitmap.Dispose()
'@|Set-Content "$root\capture-screen.ps1" -Encoding ASCII
Remove-Item "$root\screen.png" -Force -ErrorAction SilentlyContinue
$action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File $root\capture-screen.ps1"
$principal=New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\ApolloLab" -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName MoonlightScreenCapture -Action $action -Principal $principal -Force|Out-Null
Start-ScheduledTask -TaskName MoonlightScreenCapture
$deadline=(Get-Date).AddSeconds(20)
while(!(Test-Path "$root\screen.png") -and (Get-Date) -lt $deadline){Start-Sleep -Milliseconds 200}
Unregister-ScheduledTask -TaskName MoonlightScreenCapture -Confirm:$false -ErrorAction SilentlyContinue
if(!(Test-Path "$root\screen.png")){throw 'Screen capture did not complete'}
@{captured=$true;bytes=(Get-Item "$root\screen.png").Length
  motionTask=(Get-ScheduledTask -TaskName MoonlightMotionFixture -ErrorAction SilentlyContinue).State
  windows=@(Get-Process|Where-Object {$_.MainWindowTitle}|Select-Object ProcessName,MainWindowTitle)
  powershells=@(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'"|ForEach-Object{[string]$_.CommandLine})}
