param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$vm=Get-VM -Name ApolloMicrophone-Test
$firmware=Get-VMFirmware -VMName $vm.Name
@{vmState=$vm.State.ToString();secureBoot=$firmware.SecureBoot.ToString();secureBootTemplate=$firmware.SecureBootTemplate;controllers=@(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'"|Where-Object {$_.CommandLine -like '*vm_session_controller.ps1*'}|Select-Object ProcessId,CreationDate);uptime=$vm.Uptime.ToString()}
