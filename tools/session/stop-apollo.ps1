Stop-ScheduledTask -TaskName ApolloMicFullSessionServer
Get-Process sunshine -ErrorAction SilentlyContinue | Where-Object Path -eq 'C:\ApolloMicrophoneTest\apollo\sunshine.exe' | Stop-Process
'Disposable Apollo stopped'
