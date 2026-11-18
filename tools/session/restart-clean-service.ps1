$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned guest only'}
Restart-Service SunshineService
$until=(Get-Date).AddSeconds(90)
do{
  $xml=& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF'
  if($LASTEXITCODE -eq 0 -and $xml -match '<ApolloMicrophone>1</ApolloMicrophone>'){'Guest server ready';return}
  Start-Sleep -Milliseconds 500
}while((Get-Date) -lt $until)
throw 'Guest server failed to restart'
