param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$root=Join-Path (Split-Path -Parent $repo) 'microphone-speech'
$settings=Get-Content "$root\host-record-settings.json" -Raw|ConvertFrom-Json
if($settings.name -notmatch '^host-[a-z0-9-]+$' -or $settings.seconds -lt 1 -or $settings.seconds -gt 120){throw 'Invalid host recording settings'}
$process=Start-Process "$repo\build\microphone-tools\apollo-microphone-probe.exe" -ArgumentList @('--record',("$root\"+$settings.name+'.wav'),[string]$settings.seconds) -WindowStyle Hidden -PassThru -RedirectStandardOutput ("$root\"+$settings.name+'.log') -RedirectStandardError ("$root\"+$settings.name+'-error.log')
$until=(Get-Date).AddSeconds(15)
while((Get-Date) -lt $until){
  if((Get-Content ("$root\"+$settings.name+'.log') -Raw -ErrorAction SilentlyContinue) -match 'Recording configured microphone'){break}
  if($process.HasExited){throw (Get-Content ("$root\"+$settings.name+'-error.log') -Raw)}
  Start-Sleep -Milliseconds 100
}
if((Get-Date) -ge $until){throw 'Host capture initialization timed out'}
@{pid=$process.Id;name=$settings.name}|ConvertTo-Json|Set-Content "$root\host-record-process.json" -Encoding UTF8
@{recordingStarted=$true}
