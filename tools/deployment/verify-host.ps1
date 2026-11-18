param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$migration=Get-Content "$Backup\migration-result.json" -Raw|ConvertFrom-Json
$until=(Get-Date).AddSeconds(90);$ready=$false
while((Get-Date) -lt $until){
  $xml=& curl.exe --silent --fail --max-time 3 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF'
  if($LASTEXITCODE -eq 0 -and $xml -match '<ApolloMicrophone>1</ApolloMicrophone>'){$ready=$true;break}
  Start-Sleep -Milliseconds 500
}
if(!$ready){throw 'Installed server did not become ready'}
$pairingBaseline=if($migration.current_pairing_baseline){[string]$migration.current_pairing_baseline}else{"$($migration.snapshot)\installation\config\sunshine_state.json"}
$count=Assert-Pairings $pairingBaseline "$Installation\config\sunshine_state.json" -AllowAdditional
$baselineConfig=Split-Path -Parent $pairingBaseline
foreach($name in @('cacert.pem','cakey.pem')){
  if((Get-FileHash "$baselineConfig\credentials\$name").Hash -ne (Get-FileHash "$Installation\config\credentials\$name").Hash){throw 'Host TLS identity changed'}
}
$service=Get-CimInstance Win32_Service -Filter "Name='SunshineService'"
if($service.State -ne 'Running' -or $service.StartMode -ne 'Auto' -or $service.StartName -ne 'LocalSystem'){throw 'Installed streaming service configuration is unhealthy'}
$driver=Get-CimInstance Win32_SystemDriver -Filter "Name='audiorelay_virtualmic'"
if($driver.State -ne 'Running'){throw 'Signed microphone driver service stopped'}
$processes=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -EQ "$Installation\sunshine.exe")
if($processes.Count -ne 1){throw 'Expected one installed server process'}
$binary=(Get-FileHash "$Installation\sunshine.exe").Hash
if($binary -ne $migration.sha256){throw 'Installed server binary changed'}
$udp=@(Get-NetUDPEndpoint -OwningProcess $processes[0].Id -ErrorAction SilentlyContinue|Select-Object -ExpandProperty LocalPort -Unique)
$tcp=@(Get-NetTCPConnection -OwningProcess $processes[0].Id -State Listen -ErrorAction SilentlyContinue|Select-Object -ExpandProperty LocalPort -Unique)
if(47984 -notin $tcp -or 47989 -notin $tcp -or 48010 -notin $tcp){throw 'Streaming listener is missing'}
$boot=[bool](Confirm-SecureBootUEFI);if(!$boot){throw 'Secure Boot changed'}
@{server='Vibeshine';sha256=$binary;service=$service.State;startup=$service.StartMode;account=$service.StartName;microphoneService=$driver.State;secureBoot=$boot;pairedClients=$count;pairingsPermissionsAndTlsPreserved=$true;tcpListeners=$tcp;udpListeners=$udp;legacyApolloService=(Get-Service ApolloService).Status.ToString()}|ConvertTo-Json -Depth 4|Set-Content "$Backup\final-verification.json" -Encoding UTF8
@{verified=$true;server='Vibeshine';pairedClients=$count;secureBoot=$boot;microphoneService=$driver.State}
