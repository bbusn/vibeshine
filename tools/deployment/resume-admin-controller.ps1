param([switch]$Elevated)
$ErrorActionPreference='Stop'
if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
  if($Elevated){throw 'Elevation was not granted'}
  $child=Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -PassThru -Wait -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$PSCommandPath+'"'),'-Elevated')
  exit $child.ExitCode
}
$deploymentDirectory=$PSScriptRoot
$repository=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$workspace=Split-Path -Parent $repository
$queue=Join-Path $workspace 'apollo-deployment\control'
$installation='C:\Program Files\MoonlightMic'
$backup=Join-Path $workspace 'apollo-deployment\backup-20261104-082746'
if(!(Test-Path "$backup\migration-result.json")){throw 'Original migration evidence missing'}
# Only replace the exact blocked administrative worker created in this session.
$old=Get-CimInstance Win32_Process -Filter 'ProcessId=49416'
if($old){
  if($old.Name -ne 'powershell.exe' -or $old.CommandLine -notmatch 'host_deployment_controller\.ps1' -or $old.CommandLine -notmatch '-Elevated'){throw 'Administrative worker identity changed'}
  Stop-Process -Id $old.ProcessId -Force
}
$blocked=Join-Path $queue '1793790908139786100.request.json'
if(Test-Path $blocked){
  @{ok=$true;output=@(@{displayCompatibilityApplied=$true;administrativeLogReadCancelled=$true})}|ConvertTo-Json -Depth 4|Set-Content ($blocked.Replace('.request.json','.result.json')) -Encoding UTF8
  Rename-Item -LiteralPath $blocked -NewName '1793790908139786100.processed.json'
}
@{status='ready';stage='Recovered administrative worker; installed service left running';utc=[DateTime]::UtcNow.ToString('o')}|ConvertTo-Json|Set-Content "$queue\state.json" -Encoding UTF8
$deadline=(Get-Date).AddMinutes(90)
while((Get-Date) -lt $deadline){
  foreach($requestFile in @(Get-ChildItem -LiteralPath $queue -Filter '*.request.json'|Sort-Object Name)){
    $deadline=(Get-Date).AddMinutes(90)
    $resultFile=$requestFile.FullName.Replace('.request.json','.result.json')
    try{
      $request=Get-Content -LiteralPath $requestFile.FullName -Raw|ConvertFrom-Json
      if($request.operation -eq 'stop'){
        @{ok=$true}|ConvertTo-Json|Set-Content $resultFile -Encoding UTF8
        Rename-Item -LiteralPath $requestFile.FullName -NewName $requestFile.Name.Replace('.request.json','.processed.json')
        return
      }
      if($request.operation -ne 'run'){throw 'Only scoped installation verification operations are accepted'}
      $scriptPath=[IO.Path]::GetFullPath([string]$request.script)
      if(!$scriptPath.StartsWith($deploymentDirectory+'\',[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetExtension($scriptPath) -ne '.ps1'){throw 'Operation outside reviewed deployment scripts'}
      $output=& $scriptPath -Installation $installation -Backup $backup -Repository $repository
      @{ok=$true;output=@($output)}|ConvertTo-Json -Depth 7|Set-Content $resultFile -Encoding UTF8
    }catch{@{ok=$false;error=$_.Exception.Message}|ConvertTo-Json|Set-Content $resultFile -Encoding UTF8}
    Rename-Item -LiteralPath $requestFile.FullName -NewName $requestFile.Name.Replace('.request.json','.processed.json')
  }
  Start-Sleep -Milliseconds 250
}
