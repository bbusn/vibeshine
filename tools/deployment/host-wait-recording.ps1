param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$root=Join-Path (Split-Path -Parent $repo) 'microphone-speech'
$record=Get-Content "$root\host-record-process.json" -Raw|ConvertFrom-Json
if($record.name -notmatch '^host-[a-z0-9-]+$'){throw 'Unexpected host recording identity'}
$process=Get-Process -Id $record.pid -ErrorAction SilentlyContinue
if($process){
  if($process.Path -ne "$repo\build\microphone-tools\apollo-microphone-probe.exe"){throw 'Recording process identity mismatch'}
  if(!$process.WaitForExit(140000)){throw 'Host recording timed out'}
}
if((Get-Item "$root\$($record.name)-error.log").Length){throw (Get-Content "$root\$($record.name)-error.log" -Raw)}
if(!(Test-Path "$root\$($record.name).wav")){throw 'Host recording missing'}
@{recordingComplete=$true}
