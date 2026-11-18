param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
$path="$Installation\config\sunshine.conf"
$saved="$Backup\display-provider-before-$(Get-Date -Format yyyyMMdd-HHmmss).conf"
Copy-Item -LiteralPath $path -Destination $saved
$text=[IO.File]::ReadAllText($path)
$key='dd_use_sunshine_virtual_display_driver'
if($text -match "(?m)^\s*$key\s*="){
  $text=[regex]::Replace($text,"(?m)^\s*$key\s*=.*$","$key = false")
}else{$text=$text.TrimEnd()+"`r`n$key = false`r`n"}
Stop-Service SunshineService
try{[IO.File]::WriteAllText($path,$text,[Text.UTF8Encoding]::new($false))}
finally{Start-Service SunshineService}
& "$PSScriptRoot\verify-host.ps1" -Installation $Installation -Backup $Backup -Repository $Repository
@{legacyDisplayProviderEnabled=$true;configurationBackup=$saved;utc=[DateTime]::UtcNow.ToString('o')}|ConvertTo-Json|Set-Content "$Backup\display-compatibility-result.json" -Encoding UTF8
