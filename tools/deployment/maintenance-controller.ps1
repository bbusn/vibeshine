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
if(!(Test-Path "$backup\migration-result.json")){throw 'Original migration backup missing'}
@{status='ready';stage='Scoped pairing, catalog and display maintenance';utc=[DateTime]::UtcNow.ToString('o')}|ConvertTo-Json|Set-Content "$queue\state.json" -Encoding UTF8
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
      if($request.operation -ne 'run'){throw 'Only scoped deployment operations are accepted'}
      $scriptPath=[IO.Path]::GetFullPath([string]$request.script)
      if(!$scriptPath.StartsWith($deploymentDirectory+'\',[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetExtension($scriptPath) -ne '.ps1'){throw 'Operation outside reviewed deployment scripts'}
      $output=& $scriptPath -Installation $installation -Backup $backup -Repository $repository
      @{ok=$true;output=@($output)}|ConvertTo-Json -Depth 5|Set-Content $resultFile -Encoding UTF8
    }catch{@{ok=$false;error=$_.Exception.Message}|ConvertTo-Json|Set-Content $resultFile -Encoding UTF8}
    Rename-Item -LiteralPath $requestFile.FullName -NewName $requestFile.Name.Replace('.request.json','.processed.json')
  }
  Start-Sleep -Milliseconds 250
}
