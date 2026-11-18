param($Installation,$Backup,$Repository)
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
& "$repo\build\microphone-tools\vibeshine-microphone-endpoint.exe" --all
if($LASTEXITCODE){throw 'Endpoint query failed'}
