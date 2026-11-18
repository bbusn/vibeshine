$ErrorActionPreference='Stop'
$until=(Get-Date).AddSeconds(100)
do {
    try {
        $response=& curl.exe --silent --fail --max-time 2 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF'
        if($LASTEXITCODE -eq 0 -and $response -match '<root') {'Apollo HTTP ready';return}
    } catch {}
    Start-Sleep -Milliseconds 500
} while((Get-Date)-lt $until)
throw 'Apollo did not become ready'
