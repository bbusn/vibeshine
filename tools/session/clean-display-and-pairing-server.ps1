$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Restricted to the owned test guest'}
$root='C:\ApolloMicrophoneTest\apollo'
if(!(Confirm-SecureBootUEFI)){throw 'Secure Boot must be enabled in the test guest'}
Expand-Archive -LiteralPath 'C:\ApolloMicrophoneTest\official-display-driver.zip' -DestinationPath 'C:\ApolloMicrophoneTest\official-display-driver' -Force
$driver='C:\ApolloMicrophoneTest\official-display-driver'
$signature=Get-AuthenticodeSignature "$driver\SunshineVirtualDisplayDriver.cat"
if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike 'CN=SignPath Foundation,*'){throw 'Expected the official production-signed display driver'}
if(!(Test-Path 'C:\ApolloMicrophoneTest\official-display-system-probe.exit') -or [int]([IO.File]::ReadAllText('C:\ApolloMicrophoneTest\official-display-system-probe.exit').Trim()) -ne 0){throw 'Run the SYSTEM display create/remove self-test before starting this service'}
Stop-ScheduledTask -TaskName ApolloMicFullSessionServer -ErrorAction SilentlyContinue
Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -EQ "$root\sunshine.exe"|Stop-Process -Force
Copy-Item 'C:\ApolloMicrophoneTest\new-sunshine.exe' "$root\sunshine.exe" -Force
@'
sunshine_name = Vibeshine Microphone Lab
encoder = software
virtual_display_mode = per_client
dd_use_sunshine_virtual_display_driver = true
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
'@|Set-Content "$root\lab.conf" -Encoding ASCII
@'
Set-Location C:\ApolloMicrophoneTest\apollo
& .\sunshine.exe .\lab.conf *> .\server-console.log
'@|Set-Content "$root\start-server.ps1" -Encoding ASCII
New-Item -ItemType Directory -Path "$root\config" -Force|Out-Null
Copy-Item "$root\lab.conf" "$root\config\sunshine.conf" -Force
$service=Get-Service SunshineService -ErrorAction SilentlyContinue
if($service -and (Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Services\SunshineService' -Name ImagePath) -ne ('"'+$root+'\tools\sunshinesvc.exe"')){throw 'Unexpected guest Sunshine service'}
if(!$service){New-Service -Name SunshineService -BinaryPathName ('"'+$root+'\tools\sunshinesvc.exe"') -StartupType Manual|Out-Null}
Start-Service SunshineService
$until=(Get-Date).AddSeconds(90)
do{
  $xml=& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF'
  if($LASTEXITCODE -eq 0 -and $xml -match '<ApolloMicrophone>1</ApolloMicrophone>'){
    @{secureBoot=$true;officialDisplaySelfTest=$true;serverReady=$true;sha256=(Get-FileHash "$root\sunshine.exe").Hash};return
  }
  Start-Sleep -Milliseconds 500
}while((Get-Date) -lt $until)
throw 'New guest server did not become ready'
