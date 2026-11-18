$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable clipboard test VM only'}
$root='C:\ApolloMicrophoneTest'
$task='MoonlightClipboardChecks'
$report="$root\clipboard-checks-$([DateTime]::UtcNow.Ticks).json"
$action=New-ScheduledTaskAction -Execute "$root\host-clipboard-checks.exe" -Argument $report
$principal=New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\ApolloLab" -LogonType Interactive -RunLevel Highest
Register-ScheduledTask -TaskName $task -Action $action -Principal $principal -Force|Out-Null
Start-ScheduledTask -TaskName $task
$deadline=(Get-Date).AddSeconds(20)
do {
    Start-Sleep -Milliseconds 200
    $info=Get-ScheduledTaskInfo -TaskName $task
}while((Get-ScheduledTask -TaskName $task).State -eq 'Running' -and (Get-Date) -lt $deadline)
if((Get-ScheduledTask -TaskName $task).State -eq 'Running'){throw 'Clipboard test timed out'}
if(!(Test-Path $report)){throw "Clipboard test did not write results: $($info.LastTaskResult)"}
Get-Content $report -Raw -Encoding UTF8|ConvertFrom-Json
