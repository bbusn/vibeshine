param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
foreach($relative in @('config\apps.json','config\sunshine.conf')){
  $path=Join-Path $Installation $relative
  if(!(Test-Path -LiteralPath $path)){continue}
  if($relative.EndsWith('.json')){
    $data=Get-Content -LiteralPath $path -Raw|ConvertFrom-Json
    @{path=$relative;applications=@($data.apps|ForEach-Object {@{name=$_.name;uuid=$_.uuid}})}
  }else{
    @{applicationConfiguration=@([IO.File]::ReadAllLines($path)|Where-Object {$_ -match '^\s*(file_apps|apps_file|dd_use_sunshine_virtual_display_driver|virtual_display_mode)\s*='})}
  }
}
