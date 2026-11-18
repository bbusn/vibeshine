# Copies the installed server's recent logs to the laboratory folder, where they
# can be read without administrator rights, to diagnose a problem seen in real
# sessions (sound, picture, connection). Addresses are masked in the copies and
# nothing is sent anywhere. -Days chooses how far back to go.
param([int]$Days=3)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
$installation='C:\Program Files\MoonlightMic'
Assert-Installation $installation
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$destination=Join-Path (Split-Path -Parent $repo) 'microphone-speech\host-logs'
New-Item -ItemType Directory -Path $destination -Force|Out-Null
Get-ChildItem -LiteralPath $destination -File -Filter 'sunshine-*.log' -ErrorAction SilentlyContinue|Remove-Item -Force
$since=(Get-Date).AddDays(-$Days)
$copied=@()
foreach($file in @(Get-ChildItem "$installation\config\logs" -Filter 'sunshine-*.log'|Where-Object LastWriteTime -ge $since|Sort-Object Name)) {
    # The running server keeps its own log open for writing.
    $stream=[IO.File]::Open($file.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    $reader=New-Object IO.StreamReader($stream,[Text.Encoding]::UTF8)
    $target=Join-Path $destination $file.Name
    $writer=New-Object IO.StreamWriter($target,$false,(New-Object Text.UTF8Encoding($false)))
    $lines=0
    try {
        while($null -ne ($line=$reader.ReadLine())) {
            $writer.WriteLine(($line -replace '\b\d{1,3}(\.\d{1,3}){3}\b','<ip>' -replace '\b[0-9a-fA-F:]{2,}:[0-9a-fA-F:]{6,}\b','<ip6>'))
            $lines++
        }
    } finally {$writer.Dispose();$stream.Dispose()}
    $copied+=[ordered]@{name=$file.Name;lines=$lines;written=$file.LastWriteTime.ToString('o')}
}
@{to=$destination;files=$copied}|ConvertTo-Json -Depth 4
