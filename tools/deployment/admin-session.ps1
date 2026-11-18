param([switch]$Elevated,[int]$Hours=48)
# One Windows elevation prompt for a whole unattended work session.
#
# Started without elevation, this asks Windows for it once and leaves an
# administrator window open. That window runs the deployment scripts of this
# folder when invoke-admin.ps1 asks for them, shows each one as it runs, and
# does nothing else. Closing the window withdraws the access at once; it also
# closes by itself after -Hours, or when asked to stop.
$ErrorActionPreference='Stop'
if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if($Elevated){throw 'Windows elevation was not granted'}
    try {
        Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSCommandPath+'"'),'-Elevated','-Hours',$Hours)|Out-Null
    } catch {
        "L'invite Windows n'a pas ete acceptee : aucun acces administrateur n'est ouvert."
        exit 1
    }
    "Invite Windows acceptee : la fenetre 'shell administrateur' reste ouverte. La fermer retire l'acces."
    exit 0
}

$deployment=$PSScriptRoot
$repository=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worktrees=Split-Path -Parent $repository
$queue=Join-Path $worktrees 'apollo-deployment\admin-session'
New-Item -ItemType Directory -Path $queue -Force|Out-Null
# A request left by an earlier session was never meant for this one.
Get-ChildItem -LiteralPath $queue -Filter '*.request.json'|Remove-Item -Force
$Host.UI.RawUI.WindowTitle='Vibeshine - shell administrateur (fermer cette fenetre retire l acces)'
$until=(Get-Date).AddHours($Hours)
function Say([string]$text){Write-Host ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'),$text)}
function Publish([string]$status) {
    @{status=$status;pid=$PID;utc=[DateTime]::UtcNow.ToString('o');untilUtc=$until.ToUniversalTime().ToString('o')}|ConvertTo-Json|Set-Content "$queue\state.json" -Encoding UTF8
}
Say "Shell administrateur ouvert jusqu'au $($until.ToString('dd/MM HH:mm'))."
Say "Il n'execute que les scripts de $deployment"
Say 'Fermez cette fenetre pour retirer l''acces.'
Publish 'ready'
try {
    while((Get-Date) -lt $until) {
        foreach($requestFile in @(Get-ChildItem -LiteralPath $queue -Filter '*.request.json'|Sort-Object Name)) {
            $id=$requestFile.Name.Replace('.request.json','')
            $result=@{ok=$false}
            $stop=$false
            try {
                $request=Get-Content -LiteralPath $requestFile.FullName -Raw -Encoding UTF8|ConvertFrom-Json
                if($request.operation -eq 'stop') {
                    $stop=$true
                    $result=@{ok=$true}
                } elseif($request.operation -eq 'run') {
                    $scriptPath=[IO.Path]::GetFullPath([string]$request.script)
                    if(!$scriptPath.StartsWith($deployment+'\',[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetExtension($scriptPath) -ne '.ps1'){throw 'Operation outside the deployment scripts'}
                    if(!(Test-Path -LiteralPath $scriptPath)){throw "Missing script $scriptPath"}
                    $arguments=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$scriptPath+'"'))
                    foreach($argument in @($request.arguments)){if($null -ne $argument){$text=[string]$argument;if($text -match '[\s"]'){$text='"'+$text.Replace('"','\"')+'"'};$arguments+=$text}}
                    Say ('Execution : '+[IO.Path]::GetFileName($scriptPath)+' '+((@($request.arguments)|ForEach-Object{[string]$_}) -join ' '))
                    $out=Join-Path $queue "$id.out.txt"
                    $err=Join-Path $queue "$id.err.txt"
                    $child=Start-Process powershell.exe -ArgumentList $arguments -NoNewWindow -Wait -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
                    $result=@{ok=($child.ExitCode -eq 0);exitCode=$child.ExitCode
                        output=[string](Get-Content -LiteralPath $out -Raw -ErrorAction SilentlyContinue)
                        error=[string](Get-Content -LiteralPath $err -Raw -ErrorAction SilentlyContinue)}
                    Remove-Item -LiteralPath $out,$err -Force -ErrorAction SilentlyContinue
                    Say ('Termine, code '+$child.ExitCode)
                } else {
                    throw 'Unknown operation'
                }
            } catch {
                $result=@{ok=$false;exitCode=-1;error=$_.Exception.Message}
                Say ('Refuse : '+$_.Exception.Message)
            }
            $result|ConvertTo-Json -Depth 4|Set-Content (Join-Path $queue "$id.result.tmp") -Encoding UTF8
            Move-Item -LiteralPath (Join-Path $queue "$id.result.tmp") -Destination (Join-Path $queue "$id.result.json") -Force
            Remove-Item -LiteralPath $requestFile.FullName -Force
            if($stop){Say 'Arret demande : acces retire.';return}
        }
        Start-Sleep -Milliseconds 500
    }
    Say 'Duree ecoulee : acces retire.'
} finally {
    Publish 'closed'
}
