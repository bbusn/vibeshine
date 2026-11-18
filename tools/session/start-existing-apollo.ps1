$ErrorActionPreference='Stop'
Start-ScheduledTask -TaskName ApolloMicFullSessionServer
Start-Sleep -Seconds 3
$until=(Get-Date).AddSeconds(45)
do {
    $response=& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF'
    if($LASTEXITCODE -eq 0 -and $response -match '<root'){'Existing disposable Apollo ready';return}
    Start-Sleep -Milliseconds 250
}while((Get-Date)-lt $until)
throw 'Existing Apollo task did not become ready'
