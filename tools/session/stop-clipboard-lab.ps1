$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable clipboard test VM only'}
foreach($name in @('MoonlightClipboardFixture','MoonlightClipboardChecks','ApolloMicFullSessionServer')) {
    if(Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
        Disable-ScheduledTask -TaskName $name|Out-Null
    }
}
Get-Process host-clipboard-checks -ErrorAction SilentlyContinue|Where-Object Path -eq 'C:\ApolloMicrophoneTest\host-clipboard-checks.exe'|Stop-Process -Force
Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq 'C:\ApolloMicrophoneTest\apollo\sunshine.exe'|Stop-Process -Force
$key='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
if((Get-ItemPropertyValue $key -Name DefaultUserName -ErrorAction SilentlyContinue) -eq 'ApolloLab') {
    Set-ItemProperty $key -Name AutoAdminLogon -Value '0'
    Set-ItemProperty $key -Name DefaultPassword -Value ''
    Set-ItemProperty $key -Name AutoLogonCount -Value 0
}
@{guest=$env:COMPUTERNAME;secureBoot=[bool](Confirm-SecureBootUEFI);automaticLogonDisabled=(Get-ItemPropertyValue $key -Name AutoAdminLogon) -eq '0';clipboardTasksStopped=$true}
