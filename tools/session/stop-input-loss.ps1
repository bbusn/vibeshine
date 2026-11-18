$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
Stop-ScheduledTask -TaskName MoonlightShortcutLoss -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName MoonlightShortcutLoss -Confirm:$false -ErrorAction SilentlyContinue
Get-NetFirewallRule -Name MoonlightShortcutLoss -ErrorAction SilentlyContinue|Remove-NetFirewallRule
@{networkLossStopped=$true;remainingRules=@(Get-NetFirewallRule -Name MoonlightShortcutLoss -ErrorAction SilentlyContinue).Count;activity=(Get-Content 'C:\ApolloMicrophoneTest\input-loss.json' -Raw|ConvertFrom-Json)}
