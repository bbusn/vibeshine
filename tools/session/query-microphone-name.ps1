$id=(Get-ItemProperty 'HKLM:\SOFTWARE\Vibeshine\Microphone').CaptureEndpointId
$guid=$id.Substring($id.LastIndexOf('.')+1)
$properties="HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture\$guid\Properties"
$name='{a45c254e-df1c-4efd-8020-67d146a850e0},14'
@{endpointName=(Get-ItemProperty $properties).$name;pnpName=(Get-PnpDevice -InstanceId ('SWD\MMDEVAPI\'+$id)).FriendlyName;acl=(Get-Acl $properties).AccessToString;administrator=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)}|ConvertTo-Json -Compress
(Get-ItemProperty $properties).PSObject.Properties|Where-Object {$_.Value -is [string] -and $_.Value -match 'Virtual|Vibeshine'}|ForEach-Object {"$($_.Name)=$($_.Value)"}
