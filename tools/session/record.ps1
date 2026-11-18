$ErrorActionPreference='Stop'
$root='C:\ApolloMicrophoneTest'
$settings=Get-Content "$root\record-settings.json" -Raw|ConvertFrom-Json
if($settings.name -notmatch '^[a-z0-9-]+$' -or $settings.seconds -lt 1 -or $settings.seconds -gt 180){throw 'Invalid recording settings'}
$process=Start-Process "$root\apollo-microphone-probe.exe" -ArgumentList @('--record',("$root\"+$settings.name+'.wav'),([string]$settings.seconds)) -WindowStyle Hidden -PassThru -RedirectStandardOutput ("$root\"+$settings.name+'.log') -RedirectStandardError ("$root\"+$settings.name+'-error.log')
$until=(Get-Date).AddSeconds(15)
while((Get-Date) -lt $until){
    if((Get-Content ("$root\"+$settings.name+'.log') -Raw -ErrorAction SilentlyContinue) -match 'Recording configured microphone'){break}
    if($process.HasExited){throw (Get-Content ("$root\"+$settings.name+'-error.log') -Raw)}
    Start-Sleep -Milliseconds 100
}
if((Get-Date) -ge $until){throw 'Capture did not initialize before injection'}
@{pid=$process.Id;recording=$settings.name;utc=[DateTime]::UtcNow.ToString('o')} | ConvertTo-Json -Compress
