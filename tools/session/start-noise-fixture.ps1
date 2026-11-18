$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
# Fills the guest's screen with moving noise for three minutes: content no
# quantiser makes cheap, so an encoder short of bits really is short of them.
# (The rectangles of start-motion-fixture.ps1 cost almost nothing once coarsely
# quantised, and leave a software encoder most of its budget.) Closes itself;
# stop-motion-fixture.ps1 ends it earlier.
$root='C:\ApolloMicrophoneTest'
Stop-ScheduledTask -TaskName MoonlightMotionFixture -ErrorAction SilentlyContinue
@'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$form = New-Object Windows.Forms.Form
$form.FormBorderStyle = 'None'
$form.WindowState = 'Maximized'
$form.TopMost = $true
$form.BackColor = 'Black'
$random = New-Object Random 11
$tile = New-Object Drawing.Bitmap 256, 256, ([Drawing.Imaging.PixelFormat]::Format24bppRgb)
$area = New-Object Drawing.Rectangle 0, 0, 256, 256
$bits = $tile.LockBits($area, [Drawing.Imaging.ImageLockMode]::WriteOnly, $tile.PixelFormat)
$bytes = New-Object byte[] ($bits.Stride * 256)
$random.NextBytes($bytes)
[Runtime.InteropServices.Marshal]::Copy($bytes, 0, $bits.Scan0, $bytes.Length)
$tile.UnlockBits($bits)
$draw = New-Object Windows.Forms.Timer
$draw.Interval = 15
$draw.Add_Tick({
    $graphics = $form.CreateGraphics()
    $shiftX = $random.Next(256)
    $shiftY = $random.Next(256)
    for ($y = -$shiftY; $y -lt $form.Height; $y += 256) {
        for ($x = -$shiftX; $x -lt $form.Width; $x += 256) {
            $graphics.DrawImageUnscaled($tile, $x, $y)
        }
    }
    $graphics.Dispose()
})
$close = New-Object Windows.Forms.Timer
$close.Interval = 180000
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
if(!(Test-Path $ready)){throw "Noise fixture did not start: $((Get-ScheduledTaskInfo MoonlightMotionFixture).LastTaskResult)"}
@{started=$true}
