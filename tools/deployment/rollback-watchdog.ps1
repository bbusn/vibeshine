param([string]$Installation,[string]$Snapshot)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$limit=(Get-Date).AddMinutes(10)
while((Get-Date) -lt $limit){
  if(Test-Path -LiteralPath "$Snapshot\committed.json"){exit 0}
  if(Test-Path -LiteralPath "$Snapshot\rollback.json"){exit 0}
  Start-Sleep -Seconds 2
}
Restore-Apollo $Installation $Snapshot
