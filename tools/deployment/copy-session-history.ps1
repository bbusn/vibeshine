# Copies the installed server's session history (its own record of every stream:
# losses the client reported, key frames it asked for, frame timing, bitrate) to
# the laboratory folder, where it can be read without administrator rights. The
# database holds stream statistics and the names of the client devices; nothing
# is sent anywhere.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
$installation='C:\Program Files\MoonlightMic'
Assert-Installation $installation
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$destination=Join-Path (Split-Path -Parent $repo) 'microphone-speech\session-history'
New-Item -ItemType Directory -Path $destination -Force|Out-Null
$found=@()
foreach($root in @("$installation\config","$env:ProgramData\Vibeshine","$env:ProgramData\MoonlightMic","$env:ProgramData\Sunshine")) {
    if(!(Test-Path -LiteralPath $root)){continue}
    $found+=@(Get-ChildItem -LiteralPath $root -Recurse -File -Filter 'session_history.db*' -ErrorAction SilentlyContinue)
}
if(!$found.Count){throw 'No session history database found'}
$newest=$found|Where-Object Name -eq 'session_history.db'|Sort-Object LastWriteTime -Descending|Select-Object -First 1
if(!$newest){throw 'No session history database found'}
# The server keeps the database open in write-ahead mode: its companions carry
# the most recent sessions.
$copied=@()
foreach($file in Get-ChildItem -LiteralPath $newest.DirectoryName -File -Filter 'session_history.db*') {
    $target=Join-Path $destination $file.Name
    $source=[IO.File]::Open($file.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    try {
        $output=[IO.File]::Create($target)
        try{$source.CopyTo($output)}finally{$output.Dispose()}
    } finally {$source.Dispose()}
    $copied+=[ordered]@{name=$file.Name;bytes=$file.Length;written=$file.LastWriteTime.ToString('o')}
}
@{from=$newest.DirectoryName;to=$destination;files=$copied}|ConvertTo-Json -Depth 4
