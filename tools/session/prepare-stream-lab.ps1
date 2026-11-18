$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
# Starts the server build the session controller deployed, configured for the
# stream performance checks: software encoding of the guest's own display,
# adaptive pacing on, and debug logging so runtime bitrate requests are visible.
$root='C:\ApolloMicrophoneTest\apollo'
Stop-Service SunshineService -ErrorAction SilentlyContinue
Stop-ScheduledTask -TaskName ApolloMicFullSessionServer -ErrorAction SilentlyContinue
# A motion fixture left running by an earlier run would make the idle phase busy.
Stop-ScheduledTask -TaskName MoonlightMotionFixture -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'"|Where-Object CommandLine -like '*motion-fixture.ps1*'|ForEach-Object {Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue}
$processes=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq "$root\sunshine.exe")
$processes|Stop-Process -Force
foreach($process in $processes){if(!$process.WaitForExit(20000)){throw 'The owned test server did not stop'}}

# The guest starts its previous server at logon, which keeps sunshine.exe locked
# while the session controller unpacks a new build over it. Put the build under
# test in place now that nothing runs, and prove it is the one that was uploaded.
$expected=([IO.File]::ReadAllText('C:\ApolloMicrophoneTest\stream-sunshine.sha256')).Trim()
Copy-Item 'C:\ApolloMicrophoneTest\stream-sunshine.exe' "$root\sunshine.exe" -Force
if((Get-FileHash "$root\sunshine.exe").Hash -ne $expected){throw 'The server in place is not the uploaded build'}

# A driver may upload one-shot options beside the build: fileUpload ("grant" or
# "deny") sets the test client's permission to send files to this PC,
# runLevel "Limited" starts the server unelevated, which it needs to act as the
# logged-in user when it is not the SYSTEM service, and settings is a set of
# server settings (name: value) added to the laboratory's own.
$optionsPath='C:\ApolloMicrophoneTest\stream-lab-options.json'
$options=if(Test-Path $optionsPath){Get-Content $optionsPath -Raw|ConvertFrom-Json}else{[pscustomobject]@{}}
Remove-Item $optionsPath -Force -ErrorAction SilentlyContinue
$fileUploadBit=0x40000

$state=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
$candidate=Get-Content 'C:\ApolloMicrophoneTest\menu-test-client.json' -Raw|ConvertFrom-Json
$found=@($state.root.named_devices|Where-Object cert -CEQ $candidate.cert)
if(!$found.Count){$state.root.named_devices=@($state.root.named_devices)+@($candidate);$found=@($candidate)}
else{foreach($client in $found){$client.enabled=$true;$client.always_use_virtual_display=$false}}
if($options.fileUpload){
    foreach($client in $found){
        # A client without a stored value has the host's default: inputs and actions.
        [uint32]$permission=if($null -eq $client.perm){0x7001F00}else{$client.perm}
        # 4294705151 is every bit but the upload one.
        if($options.fileUpload -eq 'grant'){$permission=$permission -bor [uint32]$fileUploadBit}
        else{$permission=$permission -band [uint32]4294705151}
        $client|Add-Member -NotePropertyName perm -NotePropertyValue $permission -Force
    }
}
[IO.File]::WriteAllText("$root\lab-state.json",($state|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))

Remove-Item "$root\stream-lab.log" -Force -ErrorAction SilentlyContinue
@'
sunshine_name = Moonlight Stream Lab
encoder = software
virtual_display_mode = disabled
dd_use_sunshine_virtual_display_driver = false
dd_configuration_option = disabled
sw_preset = ultrafast
sw_tune = zerolatency
stream_audio = false
install_steam_audio_drivers = false
upnp = disabled
server_cmd = []
origin_web_ui_allowed = pc
host_adaptive_pacing = true
min_log_level = 1
file_apps = C:\ApolloMicrophoneTest\apollo\assets\apps.json
file_state = C:\ApolloMicrophoneTest\apollo\lab-state.json
credentials_file = C:\ApolloMicrophoneTest\apollo\lab-state.json
log_path = C:\ApolloMicrophoneTest\apollo\stream-lab.log
'@|Set-Content "$root\stream-lab.conf" -Encoding ASCII
$extraSettings=[ordered]@{}
if($options.settings){
    foreach($setting in $options.settings.PSObject.Properties){
        # Setting names and plain values only: this file is the server's whole configuration.
        if($setting.Name -notmatch '^[a-z0-9_]+$' -or [string]$setting.Value -notmatch '^[A-Za-z0-9_.-]*$'){throw "Unexpected laboratory setting $($setting.Name)"}
        Add-Content "$root\stream-lab.conf" -Value "$($setting.Name) = $($setting.Value)" -Encoding ASCII
        $extraSettings[$setting.Name]=[string]$setting.Value
    }
}
@'
Set-Location C:\ApolloMicrophoneTest\apollo
& .\sunshine.exe .\stream-lab.conf *> .\stream-server-console.log
'@|Set-Content "$root\start-stream-server.ps1" -Encoding ASCII
$action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File C:\ApolloMicrophoneTest\apollo\start-stream-server.ps1' -WorkingDirectory $root
$runLevel=if($options.runLevel -eq 'Limited'){'Limited'}else{'Highest'}
$principal=New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\ApolloLab" -LogonType Interactive -RunLevel $runLevel
Register-ScheduledTask -TaskName ApolloMicFullSessionServer -Action $action -Principal $principal -Force|Out-Null
Start-ScheduledTask -TaskName ApolloMicFullSessionServer

$deadline=(Get-Date).AddSeconds(180)
do {
    $xml=(& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF') -join "`n"
    if($LASTEXITCODE -eq 0 -and $xml -match '<RuntimeBitrateControl>1</RuntimeBitrateControl>'){break}
    Start-Sleep -Milliseconds 500
}while((Get-Date) -lt $deadline)
if($xml -notmatch '<RuntimeBitrateControl>1</RuntimeBitrateControl>'){
    $console=@(Get-Content "$root\stream-server-console.log" -Tail 20 -ErrorAction SilentlyContinue)
    throw "Stream lab server did not become ready: $($console -join ' | ')"
}
$cert=New-Object Security.Cryptography.X509Certificates.X509Certificate2("$root\config\credentials\cacert.pem")
[IO.File]::WriteAllBytes('C:\ApolloMicrophoneTest\menu-server-cert.der',$cert.RawData)
@{serverSha256=(Get-FileHash "$root\sunshine.exe").Hash;runtimeBitrateControl=$true;secureBoot=[bool](Confirm-SecureBootUEFI)
  runLevel=$runLevel;clientPermissions=@($found|ForEach-Object{[uint32]$_.perm});settings=$extraSettings}
