param([string]$Script,[string[]]$Arguments=@(),[int]$TimeoutSeconds=900,[switch]$Status,[switch]$Stop)
# Asks the administrator window opened by admin-session.ps1 to run one of the
# deployment scripts of this folder, waits for it and relays its output and
# exit code. -Status tells whether that window is open; -Stop closes it.
$ErrorActionPreference='Stop'
$repository=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$queue=Join-Path (Split-Path -Parent $repository) 'apollo-deployment\admin-session'

function Get-Session() {
    $path=Join-Path $queue 'state.json'
    if(!(Test-Path -LiteralPath $path)){return $null}
    $state=Get-Content -LiteralPath $path -Raw -Encoding UTF8|ConvertFrom-Json
    if($state.status -ne 'ready'){return $null}
    $process=Get-Process -Id ([int]$state.pid) -ErrorAction SilentlyContinue
    if(!$process -or $process.ProcessName -ne 'powershell'){return $null}
    if([DateTime]::Parse($state.untilUtc).ToUniversalTime() -le [DateTime]::UtcNow){return $null}
    return $state
}

$session=Get-Session
if($Status) {
    if($session){@{open=$true;untilUtc=$session.untilUtc}|ConvertTo-Json -Compress;exit 0}
    @{open=$false}|ConvertTo-Json -Compress
    exit 1
}
if(!$session){throw 'The administrator window is not open (run admin-session.ps1 and accept the Windows prompt)'}

if($Stop) {
    $request=@{operation='stop'}
} else {
    if(!$Script){throw 'Name the deployment script to run'}
    $path=if([IO.Path]::IsPathRooted($Script)){$Script}else{Join-Path $PSScriptRoot $Script}
    $request=@{operation='run';script=[IO.Path]::GetFullPath($path);arguments=@($Arguments)}
}
$id=[DateTime]::UtcNow.Ticks.ToString()
$pending=Join-Path $queue "$id.request.tmp"
$request|ConvertTo-Json -Depth 4|Set-Content $pending -Encoding UTF8
Move-Item -LiteralPath $pending -Destination (Join-Path $queue "$id.request.json")
$answer=Join-Path $queue "$id.result.json"
$deadline=(Get-Date).AddSeconds($TimeoutSeconds)
while(!(Test-Path -LiteralPath $answer)) {
    if((Get-Date) -ge $deadline){throw "No answer from the administrator window within $TimeoutSeconds seconds"}
    if(!$Stop -and !(Get-Session)){throw 'The administrator window closed before answering'}
    Start-Sleep -Milliseconds 300
}
$result=Get-Content -LiteralPath $answer -Raw -Encoding UTF8|ConvertFrom-Json
Remove-Item -LiteralPath $answer -Force -ErrorAction SilentlyContinue
if($result.output){$result.output.TrimEnd()}
if($result.error){"--- stderr ---";$result.error.TrimEnd()}
if($Stop){exit 0}
exit ([int]$result.exitCode)
