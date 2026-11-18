$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable clipboard test VM only'}
$root='C:\ApolloMicrophoneTest\apollo'
Stop-Service SunshineService -ErrorAction SilentlyContinue
Stop-ScheduledTask -TaskName ApolloMicFullSessionServer -ErrorAction SilentlyContinue
$processes=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq "$root\sunshine.exe")
$processes|Stop-Process -Force
foreach($process in $processes){if(!$process.WaitForExit(20000)){throw 'The owned test server did not stop'}}
Copy-Item "$root\sunshine.exe" "$root\sunshine-before-clipboard-fix.exe" -Force
Copy-Item 'C:\ApolloMicrophoneTest\clipboard-sunshine.exe' "$root\sunshine.exe" -Force
$state=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
$candidate=Get-Content 'C:\ApolloMicrophoneTest\menu-test-client.json' -Raw|ConvertFrom-Json
$found=@($state.root.named_devices|Where-Object cert -CEQ $candidate.cert)
if(!$found.Count){$state.root.named_devices=@($state.root.named_devices)+@($candidate)}
else{foreach($client in $found){$client.perm=[uint32]$client.perm -bor 0x20000 -bor 0x1000;$client.enabled=$true;$client.always_use_virtual_display=$false}}
[IO.File]::WriteAllText("$root\lab-state.json",($state|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
@'
sunshine_name = Moonlight Clipboard Lab
encoder = software
virtual_display_mode = disabled
dd_use_sunshine_virtual_display_driver = false
dd_configuration_option = disabled
sw_preset = ultrafast
stream_audio = false
install_steam_audio_drivers = false
upnp = disabled
server_cmd = []
origin_web_ui_allowed = pc
file_apps = C:\ApolloMicrophoneTest\apollo\assets\apps.json
file_state = C:\ApolloMicrophoneTest\apollo\lab-state.json
credentials_file = C:\ApolloMicrophoneTest\apollo\lab-state.json
log_path = C:\ApolloMicrophoneTest\apollo\clipboard-lab.log
'@|Set-Content "$root\clipboard-lab.conf" -Encoding ASCII
if(Get-Service SunshineService -ErrorAction SilentlyContinue){Start-Service SunshineService}
else {
    @'
Set-Location C:\ApolloMicrophoneTest\apollo
& .\sunshine.exe .\clipboard-lab.conf *> .\clipboard-server-console.log
'@|Set-Content "$root\start-clipboard-server.ps1" -Encoding ASCII
    $action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File C:\ApolloMicrophoneTest\apollo\start-clipboard-server.ps1' -WorkingDirectory $root
    $principal=New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\ApolloLab" -LogonType Interactive -RunLevel Highest
    Register-ScheduledTask -TaskName ApolloMicFullSessionServer -Action $action -Principal $principal -Force|Out-Null
    Start-ScheduledTask -TaskName ApolloMicFullSessionServer
}
$deadline=(Get-Date).AddSeconds(90)
do {
    $xml=(& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF') -join "`n"
    if($LASTEXITCODE -eq 0 -and $xml -match '<RuntimeBitrate>1</RuntimeBitrate>'){break}
    Start-Sleep -Milliseconds 500
}while((Get-Date) -lt $deadline)
if($xml -notmatch '<RuntimeBitrate>1</RuntimeBitrate>'){throw 'Clipboard server did not become ready'}
$cert=New-Object Security.Cryptography.X509Certificates.X509Certificate2("$root\config\credentials\cacert.pem")
[IO.File]::WriteAllBytes('C:\ApolloMicrophoneTest\menu-server-cert.der',$cert.RawData)
@{serverSha256=(Get-FileHash "$root\sunshine.exe").Hash;secureBoot=[bool](Confirm-SecureBootUEFI)}
