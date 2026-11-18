param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
Assert-Installation $Installation
foreach($path in @($Installation,"$Installation\tools","$Installation\tools\moonlight-file-picker.exe")) {
  $acl=Get-Acl -LiteralPath $path
  @{item=Split-Path -Leaf $path;owner=$acl.Owner;protected=$acl.AreAccessRulesProtected;access=@($acl.Access|ForEach-Object {@{sid=$_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value;rights=$_.FileSystemRights.ToString();type=$_.AccessControlType.ToString();inheritance=$_.InheritanceFlags.ToString()}})}
}
