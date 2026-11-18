$ErrorActionPreference = 'Stop'
$root='C:\ApolloMicrophoneTest\apollo'
Set-Location $root
@'
sunshine_name = Vibeshine Microphone Lab
encoder = software
virtual_display_mode = disabled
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
log_path = C:\ApolloMicrophoneTest\apollo\lab.log
'@ | Set-Content -LiteralPath "$root\lab.conf" -Encoding ASCII
if (!(Test-Path "$root\web-credential.clixml")) {
    $bytes=New-Object byte[] 24
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $password=[Convert]::ToBase64String($bytes)
    $credential=New-Object PSCredential('ApolloSessionLab',(ConvertTo-SecureString $password -AsPlainText -Force))
    $credential | Export-Clixml "$root\web-credential.clixml"
    & "$root\sunshine.exe" "$root\lab.conf" --creds $credential.UserName $password *> "$root\creds.log"
    if ($LASTEXITCODE) { throw 'Lab credential setup failed' }
}
@'
Set-Location C:\ApolloMicrophoneTest\apollo
& .\sunshine.exe .\lab.conf *> .\server-console.log
'@ | Set-Content "$root\start-server.ps1" -Encoding ASCII
$user=(Get-CimInstance Win32_ComputerSystem).UserName
if (!$user -or $user -notlike '*\ApolloLab') { throw 'Lab console user is not logged in' }
$action=New-ScheduledTaskAction -Execute powershell.exe -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File '+$root+'\start-server.ps1') -WorkingDirectory $root
$principal=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
Register-ScheduledTask -TaskName ApolloMicFullSessionServer -Action $action -Principal $principal -Force | Out-Null
Start-ScheduledTask -TaskName ApolloMicFullSessionServer
Start-Sleep -Seconds 8
@{processes=@(Get-Process sunshine -ErrorAction SilentlyContinue | Select-Object Id,SessionId,Path);log=@(Get-Content "$root\lab.log" -Tail 45 -ErrorAction SilentlyContinue | ForEach-Object {[string]$_})} | ConvertTo-Json -Depth 3 -Compress
