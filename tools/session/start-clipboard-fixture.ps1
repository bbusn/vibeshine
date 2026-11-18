$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable clipboard test VM only'}
$root='C:\ApolloMicrophoneTest'
Stop-ScheduledTask -TaskName MoonlightClipboardFixture -ErrorAction SilentlyContinue
$deadline=(Get-Date).AddSeconds(10)
while((Get-ScheduledTask -TaskName MoonlightClipboardFixture -ErrorAction SilentlyContinue).State -eq 'Running' -and (Get-Date) -lt $deadline){Start-Sleep -Milliseconds 100}
$report="C:\Users\ApolloLab\AppData\Local\Temp\clipboard-fixture-$([DateTime]::UtcNow.Ticks).json"
$action=New-ScheduledTaskAction -Execute "$root\host-clipboard-checks.exe" -Argument "$report --fixture"
$principal=New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\ApolloLab" -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName MoonlightClipboardFixture -Action $action -Principal $principal -Force|Out-Null
Start-ScheduledTask -TaskName MoonlightClipboardFixture
$deadline=(Get-Date).AddSeconds(15)
while(!(Test-Path $report) -and (Get-Date) -lt $deadline){Start-Sleep -Milliseconds 100}
if(!(Test-Path $report)){throw "Clipboard fixture did not start: $((Get-ScheduledTaskInfo MoonlightClipboardFixture).LastTaskResult)"}
Get-Content $report -Raw -Encoding UTF8|ConvertFrom-Json
