param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$vm=Get-VM ApolloMicrophone-Test
$memory=Get-VMMemory $vm
if($memory.DynamicMemoryEnabled){Set-VMMemory $vm -MinimumBytes $memory.Startup}
@{startupMB=$memory.Startup/1MB;maximumMB=$memory.Maximum/1MB;assignedMB=(Get-VM ApolloMicrophone-Test).MemoryAssigned/1MB;dynamic=$memory.DynamicMemoryEnabled}
