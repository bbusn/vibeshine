param([Parameter(Mandatory)][string]$Installation,[switch]$EvaluateOnly,[string]$EvaluateAt)
# Safety net for a host that is only reachable through its own stream.
#
# Runs as SYSTEM after install-stream-performance.ps1 replaced the server and its
# display settings. It watches the server log for evidence that streaming still
# works and restores the previous server and configuration by itself when it
# does not, so a bad update cannot lock its owner out.
#
#   commit    one session stayed connected for five minutes, or sessions of
#             which one held a minute add up to five minutes. A client that is
#             connected but shows a broken picture is not left on for a minute.
#   roll back two separate connection attempts of which none held a minute,
#             once three minutes have passed since the first and no session is
#             in progress (someone who streams for a few minutes, leaves and
#             comes back is using a server that works: twice, on 12 November
#             2026, that was read as a failure);
#             or the server restarted three times without a commit;
#             or the service down for two minutes
#   disarm    a week without any evidence either way
#
# -EvaluateOnly prints the verdict for the logs as they stand (at -EvaluateAt, a
# local time, if given) and changes nothing; it is how the rules are tested.
$ErrorActionPreference='Stop'
$safety=Join-Path $Installation 'rollback'
$state=Get-Content (Join-Path $safety 'armed.json') -Raw|ConvertFrom-Json
# Windows PowerShell hands the timestamp over as text, PowerShell 7 as a DateTime.
$armed=if($state.armedUtc -is [DateTime]){$state.armedUtc.ToUniversalTime().ToLocalTime()}
       else{[DateTime]::Parse([string]$state.armedUtc,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()}
$task='VibeshineStreamUpdateWatchdog'
$commitSeconds=300
# A session this long shows that the server can be reached and used.
$healthySeconds=60
$attemptWindowSeconds=180
# The installation's own start plus three restarts: a server that keeps dying.
$maximumStarts=4

# Log lines carry local timestamps: [2026-11-05 11:46:40.434]: Info: CLIENT CONNECTED
# The server writes one log file per start, named so that they sort by time.
function Read-Log {
  $events=@()
  $starts=0
  $files=@(Get-ChildItem "$Installation\config\logs" -Filter 'sunshine-*.log' -ErrorAction SilentlyContinue|Where-Object LastWriteTime -ge $armed.AddMinutes(-1)|Sort-Object Name)
  for($index=0;$index -lt $files.Count;$index++) {
    $connected=$false
    $last=$null
    $stream=[IO.File]::Open($files[$index].FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    try {
      $reader=New-Object IO.StreamReader($stream,[Text.Encoding]::UTF8)
      while($null -ne ($line=$reader.ReadLine())) {
        if($line -notmatch '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)\]: \w+: (.*)$'){continue}
        $stamp=$Matches[1]
        $text=$Matches[2]
        $time=[DateTime]::ParseExact($stamp.Substring(0,19),'yyyy-MM-dd HH:mm:ss',$null)
        if($time -lt $armed){continue}
        $last=[pscustomobject]@{time=$time;stamp=$stamp}
        $kind=if($text -match 'entered GET /(launch|resume) route'){'attempt'}
              elseif($text -eq 'CLIENT CONNECTED'){'connected'}
              elseif($text -eq 'CLIENT DISCONNECTED'){'disconnected'}
              else{$null}
        if(!$kind){continue}
        if($kind -ne 'attempt'){$connected=$kind -eq 'connected'}
        $events+=[pscustomobject]@{time=$time;stamp=$stamp;kind=$kind}
      }
    } finally {$stream.Dispose()}
    if($last){$starts++}
    # A server that stopped or crashed logs no disconnection. Its sessions ended
    # no later than its last line: only the newest log can hold a live session.
    if($connected -and $index -lt $files.Count-1) {
      $events+=[pscustomobject]@{time=$last.time;stamp=$last.stamp+'~';kind='disconnected'}
    }
  }
  return @{events=@($events|Sort-Object stamp);starts=$starts}
}

function Get-Verdict($log,[DateTime]$now) {
  $events=$log.events
  # Retries a few seconds apart belong to one attempt by the person connecting.
  $attempts=@()
  foreach($event in @($events|Where-Object kind -eq 'attempt')) {
    if(!$attempts.Count -or ($event.time-$attempts[-1]).TotalSeconds -ge 30){$attempts+=$event.time}
  }
  $connectedAt=$null
  $longest=0
  $total=0
  foreach($event in $events) {
    if($event.kind -eq 'connected'){$connectedAt=$event.time}
    elseif($event.kind -eq 'disconnected' -and $connectedAt){
      $length=($event.time-$connectedAt).TotalSeconds
      $longest=[Math]::Max($longest,$length);$total+=$length;$connectedAt=$null
    }
  }
  if($connectedAt){$length=($now-$connectedAt).TotalSeconds;$longest=[Math]::Max($longest,$length);$total+=$length}

  $verdict='wait'
  $reason=''
  if($longest -ge $commitSeconds -or ($total -ge $commitSeconds -and $longest -ge $healthySeconds)){$verdict='commit'}
  elseif($log.starts -ge $maximumStarts) {
    $verdict='rollback'
    $reason="The server started $($log.starts) times without a session lasting $commitSeconds seconds"
  }
  # A session in progress may still reach the threshold: decide once it has ended.
  elseif(!$connectedAt -and $longest -lt $healthySeconds -and $attempts.Count -ge 2 -and ($now-$attempts[0]).TotalSeconds -ge $attemptWindowSeconds) {
    $verdict='rollback'
    $reason="No session held $healthySeconds seconds after $($attempts.Count) connection attempts"
  }
  return @{verdict=$verdict;reason=$reason;attempts=$attempts.Count;serverStarts=$log.starts;longestSessionSeconds=[int]$longest;totalSessionSeconds=[int]$total;sessionInProgress=[bool]$connectedAt}
}

if($EvaluateOnly) {
  $at=if($EvaluateAt){[DateTime]::Parse($EvaluateAt)}else{Get-Date}
  Get-Verdict (Read-Log) $at|ConvertTo-Json -Compress
  exit 0
}

function Finish([string]$outcome,[hashtable]$detail) {
  $detail.outcome=$outcome
  $detail.utc=[DateTime]::UtcNow.ToString('o')
  $detail|ConvertTo-Json|Set-Content (Join-Path $safety "$outcome.json") -Encoding UTF8
  Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
  exit 0
}

function Restore-Previous([string]$reason) {
  Stop-Service SunshineService -Force -ErrorAction SilentlyContinue
  $deadline=(Get-Date).AddSeconds(30)
  while(@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq "$Installation\sunshine.exe").Count -and (Get-Date) -lt $deadline){Start-Sleep -Milliseconds 200}
  Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq "$Installation\sunshine.exe"|Stop-Process -Force -ErrorAction SilentlyContinue
  Copy-Item (Join-Path $safety 'sunshine.exe') "$Installation\sunshine.exe" -Force
  Copy-Item (Join-Path $safety 'sunshine.conf') "$Installation\config\sunshine.conf" -Force
  # The web interface of the build being withdrawn goes with it.
  $web=Join-Path $safety 'web'
  if(Test-Path $web){foreach($item in Get-ChildItem -LiteralPath $web -Force){Copy-Item -LiteralPath $item.FullName -Destination "$Installation\assets\web" -Recurse -Force}}
  Start-Service SunshineService
  Finish 'rolled-back' @{reason=$reason;restoredSha256=(Get-FileHash "$Installation\sunshine.exe").Hash}
}

$serviceDownSince=$null
$limit=$armed.AddDays(7)
while((Get-Date) -lt $limit) {
  Start-Sleep -Seconds 10
  $now=Get-Date

  if((Get-Service SunshineService -ErrorAction SilentlyContinue).Status -ne 'Running') {
    if(!$serviceDownSince){$serviceDownSince=$now}
    if(($now-$serviceDownSince).TotalSeconds -ge 120){Restore-Previous 'The streaming service stayed down for two minutes'}
    continue
  }
  $serviceDownSince=$null

  $result=Get-Verdict (Read-Log) $now
  if($result.verdict -eq 'commit'){Finish 'committed' $result}
  if($result.verdict -eq 'rollback'){Restore-Previous $result.reason}
}
Finish 'disarmed' @{reason='No connection attempt in a week'}
