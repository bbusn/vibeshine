$ErrorActionPreference='Stop'
$root='C:\ApolloMicrophoneTest'
$until=(Get-Date).AddSeconds(100)
do {
    $settings=Get-Content "$root\record-settings.json" -Raw|ConvertFrom-Json
    if($settings.name -like 'speech-file-*') {
        $file=Join-Path $root ($settings.name+'.wav')
        if((Test-Path -LiteralPath $file) -and (Get-Item -LiteralPath $file).Length -ge ($settings.seconds*96000+44)) {
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($file));return
        }
    }
    Start-Sleep -Milliseconds 250
} while((Get-Date)-lt $until)
throw 'Speech recording did not finish'
