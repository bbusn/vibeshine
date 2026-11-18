param($Installation,$Backup,$Repository)
$os=Get-CimInstance Win32_OperatingSystem
$vm=Get-VM ApolloMicrophone-Test
$before=@{};Get-Process|ForEach-Object {$before[$_.Id]=$_.CPU}
Start-Sleep -Seconds 2
$busy=@(Get-Process|Where-Object {$before.ContainsKey($_.Id)}|ForEach-Object {@{name=$_.ProcessName;cpuSeconds=($_.CPU-$before[$_.Id]);workingMB=[math]::Round($_.WorkingSet64/1MB)}}|Sort-Object {$_.cpuSeconds} -Descending|Select-Object -First 8)
@{freeMemoryMB=[math]::Round($os.FreePhysicalMemory/1024);totalMemoryMB=[math]::Round($os.TotalVisibleMemorySize/1024);hostProcessors=[Environment]::ProcessorCount;vmProcessors=(Get-VMProcessor $vm).Count;vmMemoryMB=$vm.MemoryAssigned/1MB;busy=$busy}
