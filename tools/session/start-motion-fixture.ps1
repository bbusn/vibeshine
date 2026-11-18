$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
# Fills the guest's screen with constantly changing content for four minutes, so
# the encoder has something to spend its whole bitrate on. Closes itself.
$root='C:\ApolloMicrophoneTest'
Stop-ScheduledTask -TaskName MoonlightMotionFixture -ErrorAction SilentlyContinue
@'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$form = New-Object Windows.Forms.Form
$form.FormBorderStyle = 'None'
$form.WindowState = 'Maximized'
$form.TopMost = $true
$form.BackColor = 'Black'
$random = New-Object Random 7
$draw = New-Object Windows.Forms.Timer
$draw.Interval = 15
$draw.Add_Tick({
    $graphics = $form.CreateGraphics()
    for ($i = 0; $i -lt 80; $i++) {
        $brush = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb($random.Next(256), $random.Next(256), $random.Next(256)))
        $graphics.FillRectangle($brush, $random.Next($form.Width), $random.Next($form.Height), 96, 64)
        $brush.Dispose()
    }
    $graphics.Dispose()
})
$close = New-Object Windows.Forms.Timer
$close.Interval = 240000
$close.Add_Tick({ $form.Close() })
$form.Add_Shown({ $draw.Start(); $close.Start(); Set-Content 'C:\Users\ApolloLab\AppData\Local\Temp\motion-fixture-ready.txt' ([DateTime]::UtcNow.ToString('o')) })
[Windows.Forms.Application]::Run($form)
'@|Set-Content "$root\motion-fixture.ps1" -Encoding ASCII
$ready='C:\Users\ApolloLab\AppData\Local\Temp\motion-fixture-ready.txt'
Remove-Item $ready -Force -ErrorAction SilentlyContinue
$action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File $root\motion-fixture.ps1"
$principal=New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\ApolloLab" -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName MoonlightMotionFixture -Action $action -Principal $principal -Force|Out-Null
Start-ScheduledTask -TaskName MoonlightMotionFixture
$deadline=(Get-Date).AddSeconds(20)
while(!(Test-Path $ready) -and (Get-Date) -lt $deadline){Start-Sleep -Milliseconds 200}
if(!(Test-Path $ready)){throw "Motion fixture did not start: $((Get-ScheduledTaskInfo MoonlightMotionFixture).LastTaskResult)"}
@{motion=$true;started=(Get-Content $ready -Raw).Trim()}
