$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
foreach($name in @('MoonlightMotionFixture','ApolloMicFullSessionServer')) {
    if(Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue
    }
}
Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq 'C:\ApolloMicrophoneTest\apollo\sunshine.exe'|Stop-Process -Force
$key='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
if((Get-ItemPropertyValue $key -Name DefaultUserName -ErrorAction SilentlyContinue) -eq 'ApolloLab') {
    Set-ItemProperty $key -Name AutoAdminLogon -Value '0'
    Remove-ItemProperty $key -Name DefaultPassword -ErrorAction SilentlyContinue
    Remove-ItemProperty $key -Name AutoLogonCount -ErrorAction SilentlyContinue
}
@{guest=$env:COMPUTERNAME;serverProcesses=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq 'C:\ApolloMicrophoneTest\apollo\sunshine.exe').Count;automaticLogonDisabled=(Get-ItemPropertyValue $key -Name AutoAdminLogon) -eq '0'}
