$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable guest only'}
$root='C:\ApolloMicrophoneTest\apollo'
Stop-Service SunshineService -ErrorAction SilentlyContinue
Get-Process moonlight-file-picker -ErrorAction SilentlyContinue|Where-Object Path -eq "$root\tools\moonlight-file-picker.exe"|Stop-Process -Force
Copy-Item 'C:\ApolloMicrophoneTest\new-sunshine.exe' "$root\sunshine.exe" -Force
Copy-Item 'C:\ApolloMicrophoneTest\moonlight-file-picker.exe' "$root\tools\moonlight-file-picker.exe" -Force
$state=Get-Content "$root\lab-state.json" -Raw|ConvertFrom-Json
$candidate=Get-Content 'C:\ApolloMicrophoneTest\menu-test-client.json' -Raw|ConvertFrom-Json
$found=@($state.root.named_devices|Where-Object cert -CEQ $candidate.cert)
if(!$found.Count){$state.root.named_devices=@($state.root.named_devices)+@($candidate)}
else{foreach($client in $found){$client.perm=117972736;$client.enabled=$true}}
[IO.File]::WriteAllText("$root\lab-state.json",($state|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$path='C:\ApolloMicrophoneTest\Fichier été — test.bin'
if(!(Test-Path -LiteralPath $path) -or (Get-Item -LiteralPath $path).Length -ne 33554432) {
$stream=[IO.File]::Open($path,[IO.FileMode]::Create)
try {
  $buffer=New-Object byte[] (1024*1024)
  for($i=0;$i -lt $buffer.Length;$i++){$buffer[$i]=[byte](($i*31+17)%251)}
  for($block=0;$block -lt 32;$block++){$stream.Write($buffer,0,$buffer.Length)}
}finally{$stream.Close()}
}
if(!(Get-Service SunshineService -ErrorAction SilentlyContinue)) {
  New-Service -Name SunshineService -BinaryPathName ('"'+$root+'\tools\sunshinesvc.exe"') -StartupType Manual|Out-Null
}
Start-Service SunshineService
$timer=[Diagnostics.Stopwatch]::StartNew()
do{
  try{$xml=& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF';if($LASTEXITCODE -eq 0 -and $xml -match '<RuntimeBitrate>1</RuntimeBitrate>'){break}}catch{}
  Start-Sleep -Milliseconds 500
}while($timer.Elapsed.TotalSeconds -lt 120)
if(($xml -join "`n") -notmatch '<RuntimeBitrate>1</RuntimeBitrate>'){throw 'New guest server not ready'}
$cert=New-Object Security.Cryptography.X509Certificates.X509Certificate2("$root\config\credentials\cacert.pem")
[IO.File]::WriteAllBytes('C:\ApolloMicrophoneTest\menu-server-cert.der',$cert.RawData)
@{fixtureSha256=(Get-FileHash $path).Hash;fixtureSize=(Get-Item $path).Length;serverSha256=(Get-FileHash "$root\sunshine.exe").Hash;pickerSha256=(Get-FileHash "$root\tools\moonlight-file-picker.exe").Hash;secureBoot=[bool](Confirm-SecureBootUEFI)}
