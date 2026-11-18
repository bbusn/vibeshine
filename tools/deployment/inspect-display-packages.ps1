param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
foreach($device in Get-PnpDevice -Class Display -PresentOnly){
  if($device.InstanceId -notlike 'ROOT\*'){continue}
  @{name=$device.FriendlyName;id=$device.InstanceId;hardware=@((Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds').Data);inf=(Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_DriverInfPath').Data;provider=(Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_DriverProvider').Data;status=$device.Status}
}
