$ErrorActionPreference='Stop'
Expand-Archive -LiteralPath C:\ApolloMicrophoneTest\session-update.zip -DestinationPath C:\ApolloMicrophoneTest\apollo -Force
Start-ScheduledTask -TaskName ApolloMicFullSessionServer
Start-Sleep -Seconds 4
$until=(Get-Date).AddSeconds(90)
do {
    $response=& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF'
    if($LASTEXITCODE -eq 0 -and $response -match '<root') { 'Apollo HTTP ready';return }
    Start-Sleep -Milliseconds 500
} while((Get-Date)-lt $until)
throw 'Apollo did not become ready after deployment'
