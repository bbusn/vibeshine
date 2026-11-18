$ErrorActionPreference='Stop'
$root='C:\ApolloMicrophoneTest'
$settings=Get-Content "$root\record-settings.json" -Raw|ConvertFrom-Json
$until=(Get-Date).AddSeconds(180)
do {
    $file=Join-Path $root ($settings.name+'.wav')
    if((Test-Path -LiteralPath $file) -and (Get-Item -LiteralPath $file).Length -ge ($settings.seconds*96000+44)) {'Recording complete';return}
    if(Test-Path ($root+'\'+$settings.name+'-error.log')) {
        $errorText=Get-Content ($root+'\'+$settings.name+'-error.log') -Raw
        if($errorText){throw $errorText}
    }
    Start-Sleep -Milliseconds 250
} while((Get-Date)-lt $until)
throw 'Capture did not finish'
