$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned VM only'}
# Makes another active capture endpoint the recording device of every role, as
# Windows or its user may do, so that a test can see the server take it back
# when the client's microphone comes up again.
$tool='C:\ApolloMicrophoneTest\vibeshine-microphone-endpoint.exe'
$configured=(Get-ItemProperty 'HKLM:\SOFTWARE\Vibeshine\Microphone').CaptureEndpointId
$other=$null
foreach($line in @(& $tool --all|Where-Object{$_ -like 'capture available=*'})) {
    $id=([string]$line) -replace '^.* id=',''
    if($id -ne $configured){$other=$id;break}
}
if(!$other){@{displaced=$false;reason='No other active capture endpoint in this guest'};return}
$file=Join-Path $env:TEMP 'microphone-default-displace.txt'
Set-Content -LiteralPath $file -Value "1 0 $other","1 1 $other","1 2 $other" -Encoding ASCII
& $tool --restore-defaults $file|Out-Null
if($LASTEXITCODE){throw 'Default endpoint change failed'}
@{displaced=$true;to=$other}
