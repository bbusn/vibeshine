param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$marker="$Backup\active-validation-client.json"
if(!(Test-Path $marker)){@{temporaryClientRemoved=$false;noActiveValidationClient=$true};return}
$candidate=Get-Content $marker -Raw|ConvertFrom-Json
$path="$Installation\config\sunshine_state.json"
Stop-Service SunshineService
try{
  $state=Get-Content $path -Raw|ConvertFrom-Json
  $matches=@($state.root.named_devices|Where-Object uuid -EQ $candidate.uuid)
  if($matches.Count -ne 1 -or $matches[0].cert -cne $candidate.cert){throw 'Temporary client identity mismatch'}
  $state.root.named_devices=@($state.root.named_devices|Where-Object uuid -NE $candidate.uuid)
  [IO.File]::WriteAllText("$path.validation.tmp",($state|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
  [IO.File]::Replace("$path.validation.tmp",$path,"$Backup\host-session-post-test.json")
  $count=Assert-Pairings "$Backup\host-session-clients-before.json" $path -AllowAdditional
  Rename-Item -LiteralPath $marker -NewName "completed-validation-client-$($candidate.uuid).json"
}finally{Start-Service SunshineService}
@{temporaryClientRemoved=$true;clientsPreserved=$count;secureBoot=[bool](Confirm-SecureBootUEFI);service=(Get-Service SunshineService).Status.ToString()}
