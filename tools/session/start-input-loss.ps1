$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
$name='MoonlightShortcutLoss'
Get-NetFirewallRule -Name $name -ErrorAction SilentlyContinue|Remove-NetFirewallRule
$peer=(Get-NetFirewallRule -Name ApolloMicSession-TCP|Get-NetFirewallAddressFilter).RemoteAddress
New-NetFirewallRule -Name $name -DisplayName $name -Direction Inbound -Protocol UDP -LocalPort 47999 -RemoteAddress $peer -Action Block -Enabled False|Out-Null
@'
$ErrorActionPreference='Stop'
$policy=New-Object -ComObject HNetCfg.FwPolicy2
$rule=$policy.Rules.Item('MoonlightShortcutLoss')
try {
  @{running=$true;cycles=0}|ConvertTo-Json|Set-Content 'C:\ApolloMicrophoneTest\input-loss.json'
  for($i=0;$i -lt 150;$i++) {
    $rule.Enabled=$true;Start-Sleep -Milliseconds 120
    $rule.Enabled=$false;Start-Sleep -Milliseconds 480
    @{running=$true;cycles=$i+1}|ConvertTo-Json|Set-Content 'C:\ApolloMicrophoneTest\input-loss.json'
  }
}finally{
  $rule.Enabled=$false
  @{running=$false;cycles=$i}|ConvertTo-Json|Set-Content 'C:\ApolloMicrophoneTest\input-loss.json'
}
'@|Set-Content -LiteralPath 'C:\ApolloMicrophoneTest\run-input-loss.ps1' -Encoding UTF8
Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
$action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File C:\ApolloMicrophoneTest\run-input-loss.ps1'
$principal=New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Force|Out-Null
Start-ScheduledTask -TaskName $name
@{networkLossStarted=$true;location='receiving VM';blockedMilliseconds=120;openMilliseconds=480;port=47999}
