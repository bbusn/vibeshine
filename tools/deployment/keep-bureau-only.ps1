param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$snapshot=([IO.File]::ReadAllText("$Backup\active-maintenance-snapshot.txt")).Trim()
Stop-Service SunshineService
try{
  $path="$Installation\config\apps.json"
  Copy-Item -LiteralPath $path -Destination "$snapshot\apps-before-cleanup.json"
  $apps=Get-Content -LiteralPath $path -Raw|ConvertFrom-Json
  $bureau=@($apps.apps|Where-Object name -CEQ 'Bureau')
  if($bureau.Count -ne 1){throw 'Expected exactly one retained Bureau application'}
  $removed=@{}
  if($apps.PSObject.Properties.Name -contains 'removed-system-apps'){
    foreach($property in $apps.'removed-system-apps'.PSObject.Properties){$removed[$property.Name]=$property.Value}
  }
  foreach($entry in @($apps.apps|Where-Object name -CNE 'Bureau')){
    if($entry.uuid -eq '9a1c5a25-58fe-40e0-b9aa-7d3f00000006'){$removed.input=$entry}
    elseif($entry.uuid -eq '9a1c5a25-58fe-40e0-b9aa-7d3f00000005'){$removed.monitor=$entry}
    elseif($entry.name -eq 'Desktop'){$removed.desktop=$entry}
  }
  if(!$removed.ContainsKey('input')){$removed.input=@{name='Remote Input';uuid='9a1c5a25-58fe-40e0-b9aa-7d3f00000006'}}
  if(!$removed.ContainsKey('monitor')){$removed.monitor=@{name='Remote Monitor';uuid='9a1c5a25-58fe-40e0-b9aa-7d3f00000005'}}
  $apps.apps=$bureau
  $apps|Add-Member -NotePropertyName 'removed-system-apps' -NotePropertyValue $removed -Force
  [IO.File]::WriteAllText("$path.maintenance.tmp",($apps|ConvertTo-Json -Depth 35),[Text.UTF8Encoding]::new($false))
  [IO.File]::Replace("$path.maintenance.tmp",$path,"$snapshot\apps-before-replace.json")
  $count=Assert-Pairings "$snapshot\config\sunshine_state.json" "$Installation\config\sunshine_state.json" -AllowAdditional
}finally{Start-Service SunshineService}
@{applications=@('Bureau');pairedClients=$count;systemApplicationsRemainRemoved=$true}
