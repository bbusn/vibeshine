# Why the last update was rolled back: the watchdog's own verdict, and what the
# server it withdrew logged between being armed and being replaced. Only the
# lines that describe connections, sessions, the encoder, warnings and errors
# are returned; addresses are masked. The folders are readable by
# administrators only, so this runs through the administrator window.
# -Everything returns every line of that period instead of the selection.
param([switch]$Everything)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
$installation='C:\Program Files\MoonlightMic'
Assert-Installation $installation
$safety=Join-Path $installation 'rollback'
$report=[ordered]@{}
foreach($outcome in @('armed','committed','rolled-back','disarmed')) {
    $path=Join-Path $safety "$outcome.json"
    if(Test-Path -LiteralPath $path){$report[$outcome]=Get-Content -LiteralPath $path -Raw -Encoding UTF8|ConvertFrom-Json}
}
$armed=if($report.armed){[DateTime]::Parse($report.armed.armedUtc).ToLocalTime()}else{(Get-Date).AddHours(-2)}
$until=if($report['rolled-back']){[DateTime]::Parse($report['rolled-back'].utc).ToLocalTime()}else{Get-Date}
$wanted='entered GET /|CLIENT (CONNECTED|DISCONNECTED)|Error|Warning|Fatal|Creating encoder|NvEnc|nvenc|Encoder|encoder|Adaptive|Quality cap|Encoded size|bitrate|Requested frame rate|Session ended|Ping Timeout|terminat|microphone|Microphone|streamOptions|Unable|failed|Failed|refus|Refus|display|Display'
$files=@(Get-ChildItem "$installation\config\logs" -Filter 'sunshine-*.log'|Where-Object LastWriteTime -ge $armed.AddMinutes(-1)|Sort-Object Name)
$logs=@()
foreach($file in $files) {
    $lines=@()
    $total=0
    # The running server keeps its own log open for writing.
    $stream=[IO.File]::Open($file.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    $reader=New-Object IO.StreamReader($stream,[Text.Encoding]::UTF8)
    $content=@()
    try{while($null -ne ($line=$reader.ReadLine())){$content+=$line}}finally{$stream.Dispose()}
    foreach($line in $content) {
        $total++
        if($line -notmatch '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)'){continue}
        $time=[DateTime]::ParseExact($Matches[1],'yyyy-MM-dd HH:mm:ss',$null)
        if($time -lt $armed.AddSeconds(-5) -or $time -gt $until.AddSeconds(5)){continue}
        if(!$Everything -and $line -notmatch $wanted){continue}
        $text=$line -replace '\b\d{1,3}(\.\d{1,3}){3}\b','<ip>' -replace '\b[0-9a-fA-F:]{2,}:[0-9a-fA-F:]{6,}\b','<ip6>'
        $lines+=$text.Substring(0,[Math]::Min(260,$text.Length))
    }
    # The start, where the encoder is chosen, and the end, where the sessions are.
    if(!$Everything -and $lines.Count -gt 170){$lines=@($lines|Select-Object -First 60)+@('...')+@($lines|Select-Object -Last 110)}
    $logs+=[ordered]@{file=$file.Name;written=$file.LastWriteTime.ToString('HH:mm:ss');totalLines=$total;lines=$lines}
}
$report.logs=$logs
$report|ConvertTo-Json -Depth 6
