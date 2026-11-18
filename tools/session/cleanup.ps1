$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Cleanup is restricted to the disposable lab guest'}
Stop-ScheduledTask -TaskName MoonlightShortcutFixture -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName MoonlightShortcutFixture -Confirm:$false -ErrorAction SilentlyContinue
Stop-ScheduledTask -TaskName MoonlightShortcutLoss -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName MoonlightShortcutLoss -Confirm:$false -ErrorAction SilentlyContinue
Get-NetFirewallRule -Name MoonlightShortcutLoss -ErrorAction SilentlyContinue|Remove-NetFirewallRule
$root='C:\ApolloMicrophoneTest\apollo'
$service=Get-Service SunshineService -ErrorAction SilentlyContinue
if($service){
    $image=Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Services\SunshineService' -Name ImagePath
    if($image -ne ('"'+$root+'\tools\sunshinesvc.exe"')){throw 'Unexpected guest service; cleanup refused'}
    Stop-Service SunshineService -Force
    & sc.exe delete SunshineService|Out-Null
}
Stop-ScheduledTask -TaskName ApolloMicFullSessionServer -ErrorAction SilentlyContinue
Get-Process sunshine -ErrorAction SilentlyContinue | Where-Object Path -eq "$root\sunshine.exe" | Stop-Process
Unregister-ScheduledTask -TaskName ApolloMicFullSessionServer -Confirm:$false -ErrorAction SilentlyContinue
Get-NetFirewallRule -Name 'ApolloMicSession-*' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
foreach($name in @('login.json','lab-cookies.txt','pin.json')) {
    Remove-Item -LiteralPath (Join-Path $root $name) -Force -ErrorAction SilentlyContinue
}
$key='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
if((Get-ItemPropertyValue -LiteralPath $key -Name DefaultUserName) -eq 'ApolloLab') {
    Set-ItemProperty -LiteralPath $key -Name AutoAdminLogon -Value '0'
    Remove-ItemProperty -LiteralPath $key -Name DefaultPassword -ErrorAction SilentlyContinue
    Remove-ItemProperty -LiteralPath $key -Name AutoLogonCount -ErrorAction SilentlyContinue
}
@{guest=$env:COMPUTERNAME;apolloProcesses=@(Get-Process sunshine -ErrorAction SilentlyContinue | Where-Object Path -eq "$root\sunshine.exe").Count;labFirewallRules=@(Get-NetFirewallRule -Name 'ApolloMicSession-*' -ErrorAction SilentlyContinue).Count;labPlaintextFiles=@('login.json','lab-cookies.txt','pin.json' | Where-Object {Test-Path -LiteralPath (Join-Path $root $_)}).Count} | ConvertTo-Json -Compress
