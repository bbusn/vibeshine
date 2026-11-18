param([switch]$Elevated,[switch]$Recover,[switch]$PrepareOnly,[switch]$SignedDriverOnly,[string]$BuildDirectory='build\microphone-release')
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$workspace = Split-Path -Parent $repo
$lab = Join-Path $workspace 'microphone-vm'
$queue = Join-Path $lab 'session-control'
$name = 'ApolloMicrophone-Test'
$guestRoot = 'C:\ApolloMicrophoneTest'
New-Item -ItemType Directory -Force -Path $queue | Out-Null
function State([string]$stage,[string]$status='running') {
    @{status=$status;stage=$stage;utc=[DateTime]::UtcNow.ToString('o')} | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $queue 'state.json') -Encoding UTF8
}
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if ($Elevated) { throw 'Windows elevation was not granted' }
    State 'Waiting for Windows elevation for the complete session laboratory'
    try {
        $arguments=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSCommandPath+'"'),'-Elevated','-BuildDirectory',('"'+$BuildDirectory+'"'))
        if($Recover){$arguments+='-Recover'}
        $process = Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList $arguments
        exit $process.ExitCode
    } catch { State $_.Exception.Message 'failed'; throw }
}
$session = $null
$adapter = $null
$previousSwitch = $null
$ownedVm = $false
function ConnectGuest {
    $until = (Get-Date).AddMinutes(5)
    do {
        $candidate = $null
        try {
            $candidate = New-PSSession -VMName $name -Credential $credential
            $identity = Invoke-Command -Session $candidate -ScriptBlock { $env:COMPUTERNAME }
            if ($identity -ne 'APOLLO-MICTEST') { throw 'Unexpected guest identity' }
            # PowerShell Direct is available before Windows management providers.
            Invoke-Command -Session $candidate -ScriptBlock {
                Get-CimInstance Win32_ComputerSystem -ErrorAction Stop | Out-Null
                Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Out-Null
            }
            return $candidate
        } catch {
            if ($candidate) { Remove-PSSession $candidate -ErrorAction SilentlyContinue }
            Start-Sleep -Seconds 3
        }
    } while ((Get-Date) -lt $until)
    throw 'Guest PowerShell Direct did not become ready'
}
function HostPath([string]$path) {
    $resolved = [IO.Path]::GetFullPath($path)
    $allowed = @($repo,(Join-Path $workspace 'moonlight-microphone'),(Join-Path $workspace 'microphone-speech'),$lab)
    foreach ($root in $allowed) {
        if ($resolved.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)) { return $resolved }
    }
    throw 'Host path is outside the authorized microphone worktrees'
}
function GuestPath([string]$path) {
    $resolved = [IO.Path]::GetFullPath($path)
    if (!$resolved.StartsWith($guestRoot+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Guest path is outside the disposable microphone laboratory' }
    return $resolved
}
function Get-GuestConsoleUser {
    Invoke-Command -Session $session -ScriptBlock {
        if(-not ('MicrophoneLabConsole' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MicrophoneLabConsole {
  [DllImport("kernel32.dll")] static extern uint WTSGetActiveConsoleSessionId();
  [DllImport("wtsapi32.dll",CharSet=CharSet.Unicode)] static extern bool WTSQuerySessionInformationW(IntPtr server,uint id,int info,out IntPtr data,out uint size);
  [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr data);
  public static string User() {IntPtr data;uint size;if(!WTSQuerySessionInformationW(IntPtr.Zero,WTSGetActiveConsoleSessionId(),5,out data,out size))return "";try{return Marshal.PtrToStringUni(data);}finally{WTSFreeMemory(data);}}
}
'@
        }
        $user=[MicrophoneLabConsole]::User()
        if($user){return "$env:COMPUTERNAME\$user"}
        return ''
    }
}
try {
    Import-Module Hyper-V
    $vm = Get-VM -Name $name
    $expected = Join-Path $lab 'Windows11.vhdx'
    $owned = @(Get-VMHardDiskDrive -VMName $name | Where-Object {
        $candidate = $_.Path
        while ($candidate -and $candidate -ne $expected) { $candidate = (Get-VHD -Path $candidate).ParentPath }
        $candidate -eq $expected
    })
    if ($owned.Count -ne 1) { throw 'The VM does not own the expected laboratory disk' }
    $ownedVm = $true
    if($Recover -and $vm.State -ne 'Off') {
        # Explicit recovery of this verified disposable lab after a hung guest shutdown.
        Stop-VM -Name $name -TurnOff -Force -Confirm:$false
        $vm=Get-VM -Name $name
    }
    $switch = @(Get-VMSwitch | Where-Object { $_.SwitchType -eq 'Internal' -and $_.Name -match '^(Default Switch|Commutateur par d.faut)$' })
    if ($switch.Count -ne 1) { throw 'The existing default switch could not be identified' }
    $adapter = @(Get-VMNetworkAdapter -VMName $name)
    if ($adapter.Count -ne 1) { throw 'Unexpected VM network layout' }
    $previousSwitch = $adapter[0].SwitchName
    $adapter[0] | Connect-VMNetworkAdapter -SwitchName $switch[0].Name
    $hostAddress = @(Get-NetIPAddress -InterfaceAlias ('vEthernet ('+$switch[0].Name+')') -AddressFamily IPv4 | Where-Object IPAddress -NotLike '169.254.*')
    if ($hostAddress.Count -ne 1) { throw 'Ambiguous host test address' }
    if ($vm.State -ne 'Running') { Start-VM -Name $name }
    $credential = Import-Clixml -LiteralPath (Join-Path $lab 'credential.clixml')
    $session = ConnectGuest
    $alreadySecure=Invoke-Command -Session $session -ScriptBlock {try {Confirm-SecureBootUEFI}catch {$false}}
    if($SignedDriverOnly -and !$alreadySecure) {
        State 'Enabling Secure Boot for signed-driver tests in the disposable VM'
        Invoke-Command -Session $session -ScriptBlock {
            & bcdedit.exe /set testsigning off | Out-Null
            if($LASTEXITCODE){throw 'Guest test signing could not be disabled'}
            Start-Process shutdown.exe -WindowStyle Hidden -ArgumentList @('/s','/t','2')
        }
        Remove-PSSession $session;$session=$null
        $shutdownDeadline=(Get-Date).AddSeconds(60)
        while((Get-VM -Name $name).State -ne 'Off' -and (Get-Date)-lt $shutdownDeadline){Start-Sleep -Seconds 2}
        if((Get-VM -Name $name).State -ne 'Off'){throw 'Guest did not shut down for Secure Boot configuration'}
        Set-VMFirmware -VMName $name -EnableSecureBoot On
        Start-VM -Name $name
        $session=ConnectGuest
        $secureBoot=Invoke-Command -Session $session -ScriptBlock {Confirm-SecureBootUEFI}
        if(!$secureBoot){throw 'Guest Secure Boot is not enabled'}
    }
    State 'Preparing guest console and copying the real Apollo application'
    Invoke-Command -Session $session -ArgumentList $credential -ScriptBlock {
        param($testCredential)
        $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
        Set-ItemProperty -LiteralPath $key -Name AutoAdminLogon -Value '1'
        Set-ItemProperty -LiteralPath $key -Name DefaultUserName -Value $testCredential.UserName
        Set-ItemProperty -LiteralPath $key -Name DefaultDomainName -Value $env:COMPUTERNAME
        Set-ItemProperty -LiteralPath $key -Name DefaultPassword -Value $testCredential.GetNetworkCredential().Password
        Set-ItemProperty -LiteralPath $key -Name AutoLogonCount -Type DWord -Value 8
        New-Item -ItemType Directory -Force -Path 'C:\ApolloMicrophoneTest\apollo' | Out-Null
    }
    $console = Get-GuestConsoleUser
    if (!$console) {
        Invoke-Command -Session $session -ScriptBlock { Start-Process shutdown.exe -WindowStyle Hidden -ArgumentList @('/r','/t','2') }
        Remove-PSSession $session
        Start-Sleep -Seconds 15
        $session = ConnectGuest
    }
    $until = (Get-Date).AddMinutes(2)
    do {
        $console = Get-GuestConsoleUser
        if ($console -match '\\ApolloLab$') { break }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $until)
    if ($console -notmatch '\\ApolloLab$') { throw 'The guest console is not logged on' }
    $build=[IO.Path]::GetFullPath((Join-Path $repo $BuildDirectory))
    if(!$build.StartsWith((Join-Path $repo 'build')+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Apollo build is outside this test repository'}
    $payload = Join-Path $lab 'apollo-session-payload.zip'
    if(!$PrepareOnly) {
        Compress-Archive -LiteralPath (Join-Path $build 'sunshine.exe'),(Join-Path $build 'assets') -DestinationPath $payload -Force
        Copy-Item -LiteralPath $payload -Destination 'C:\ApolloMicrophoneTest\apollo-session-payload.zip' -ToSession $session
    }
    Copy-Item -LiteralPath (Join-Path $repo 'build\microphone-tools\apollo-microphone-probe.exe') -Destination 'C:\ApolloMicrophoneTest\apollo-microphone-probe.exe' -ToSession $session
    $guestAddress = $null
    $until = (Get-Date).AddMinutes(1)
    do {
        $guestAddress = Invoke-Command -Session $session -ScriptBlock { Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1 -ExpandProperty IPAddress }
        if ($guestAddress) { break }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $until)
    if (!$guestAddress) { throw 'Guest network address unavailable' }
    State 'Expanding Apollo and configuring the guest-only firewall'
    Invoke-Command -Session $session -ArgumentList $hostAddress[0].IPAddress,[bool]$PrepareOnly -ScriptBlock {
        param($peer,$prepareOnly)
        if(!$prepareOnly){Expand-Archive -LiteralPath 'C:\ApolloMicrophoneTest\apollo-session-payload.zip' -DestinationPath 'C:\ApolloMicrophoneTest\apollo' -Force}
        Get-NetFirewallRule -Name 'ApolloMicSession-*' -ErrorAction SilentlyContinue|Remove-NetFirewallRule
        New-NetFirewallRule -Name 'ApolloMicSession-TCP' -DisplayName 'Apollo microphone session lab' -Direction Inbound -Action Allow -Protocol TCP -LocalPort 47984,47989,47990,48010 -RemoteAddress $peer | Out-Null
        New-NetFirewallRule -Name 'ApolloMicSession-UDP' -DisplayName 'Apollo microphone session lab' -Direction Inbound -Action Allow -Protocol UDP -LocalPort 47998,47999,48000 -RemoteAddress $peer | Out-Null
    }
    $binaryHash=$null
    if(!$PrepareOnly){$binaryHash=(Get-FileHash -LiteralPath (Join-Path $build 'sunshine.exe') -Algorithm SHA256).Hash}
    @{host=[string]$guestAddress;peer=$hostAddress[0].IPAddress;vm=$name;build=$BuildDirectory;apolloSha256=$binaryHash;secureBootGuest=[bool]$SignedDriverOnly;preparedOnly=[bool]$PrepareOnly} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $queue 'ready.json') -Encoding UTF8
    State 'Ready for complete-session tests in the disposable guest'
    $until = (Get-Date).AddMinutes(90)
    while ((Get-Date) -lt $until) {
        $requests = @(Get-ChildItem -LiteralPath $queue -Filter '*.request.json' -File | Sort-Object Name)
        if (!$requests.Count) { Start-Sleep -Milliseconds 250; continue }
        foreach ($file in $requests) {
            # Keep the bounded lab alive while authorized test work is active.
            $until=(Get-Date).AddMinutes(90)
            $request = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
            $resultFile = $file.FullName.Replace('.request.json','.result.json')
            try {
                if ($request.operation -eq 'stop') {
                    @{ok=$true} | ConvertTo-Json | Set-Content -LiteralPath $resultFile
                    Rename-Item -LiteralPath $file.FullName -NewName $file.Name.Replace('.request.json','.processed.json')
                    State 'Complete-session laboratory stopped' 'passed'
                    return
                } elseif ($request.operation -eq 'run') {
                    # Dynamic test scripts execute only inside this verified VM.
                    $script = HostPath $request.script
                    if (!$script.StartsWith($PSScriptRoot+'\session\',[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetExtension($script) -ne '.ps1') { throw 'Guest script is outside tools/session' }
                    $body = [IO.File]::ReadAllText($script)
                    $output = Invoke-Command -Session $session -ScriptBlock ([ScriptBlock]::Create($body))
                    @{ok=$true;output=@($output)} | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $resultFile -Encoding UTF8
                } elseif ($request.operation -eq 'upload') {
                    $source = HostPath $request.source
                    $destination = GuestPath $request.destination
                    Copy-Item -LiteralPath $source -Destination $destination -ToSession $session -Force
                    @{ok=$true} | ConvertTo-Json | Set-Content -LiteralPath $resultFile
                } elseif ($request.operation -eq 'download') {
                    $source = GuestPath $request.source
                    $destination = HostPath $request.destination
                    Copy-Item -LiteralPath $source -Destination $destination -FromSession $session -Force
                    @{ok=$true} | ConvertTo-Json | Set-Content -LiteralPath $resultFile
                } else { throw 'Unsupported laboratory operation' }
            } catch {
                @{ok=$false;error=$_.Exception.Message} | ConvertTo-Json | Set-Content -LiteralPath $resultFile -Encoding UTF8
            }
            Rename-Item -LiteralPath $file.FullName -NewName $file.Name.Replace('.request.json','.processed.json')
        }
    }
    throw 'Complete-session laboratory reached its ninety-minute idle limit'
} catch {
    @{message=$_.Exception.Message;stack=$_.ScriptStackTrace;position=$_.InvocationInfo.PositionMessage} | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $queue 'error.json') -Encoding UTF8
    State $_.Exception.Message 'failed'; throw
}
finally {
    if ($session) {
        Invoke-Command -Session $session -ScriptBlock {
            Get-Process -Name sunshine -ErrorAction SilentlyContinue | Where-Object Path -eq 'C:\ApolloMicrophoneTest\apollo\sunshine.exe' | Stop-Process -ErrorAction SilentlyContinue
            Get-NetFirewallRule -Name 'ApolloMicSession-*' -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
        } -ErrorAction SilentlyContinue
        Remove-PSSession $session
    }
    if ($adapter) {
        if ($previousSwitch) { $adapter[0] | Connect-VMNetworkAdapter -SwitchName $previousSwitch }
        else { $adapter[0] | Disconnect-VMNetworkAdapter }
    }
    if ($ownedVm -and (Get-VM -Name $name -ErrorAction SilentlyContinue).State -eq 'Running') { Stop-VM -Name $name -Confirm:$false }
}
