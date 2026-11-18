# Read-only: what decides how this PC's system clock ticks (boot options, timer
# devices, hypervisor state, virtual machines running), to diagnose late timer
# wake-ups that break the audio the host captures. Changes nothing.
$ErrorActionPreference='Continue'
$report=[ordered]@{}
$report.boot=@(& bcdedit.exe /enum '{current}' 2>&1|ForEach-Object{[string]$_}|Where-Object{$_ -match 'hypervisor|platform|tick|tsc|clock|x2apic|numproc|nx|description|debug|testsigning|vsm|isolat|loadoptions|groupsize|maxgroup'})
$report.hypervisorSettings=@(& bcdedit.exe /enum '{hypervisorsettings}' 2>&1|ForEach-Object{[string]$_}|Select-Object -First 20)
$report.timerDevices=@(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue|Where-Object{$_.InstanceId -match 'PNP0103|PNP0B00|PNP0100|PNP0C08|VMBUS|ACPI\\HPET'}|ForEach-Object{"$($_.Status) $($_.FriendlyName) [$($_.InstanceId)]"})
try{$report.virtualMachines=@(Get-VM -ErrorAction Stop|ForEach-Object{"$($_.Name): $($_.State), automatic start $($_.AutomaticStartAction), cpu $($_.CPUUsage) %, up $($_.Uptime)"})}catch{$report.virtualMachines=@("Get-VM: $($_.Exception.Message)")}
$report.features=@(Get-WindowsOptionalFeature -Online -ErrorAction SilentlyContinue|Where-Object{$_.FeatureName -match 'Hyper-V|VirtualMachinePlatform|HypervisorPlatform|Containers|Subsystem-Linux|Sandbox|DeviceGuard'}|ForEach-Object{"$($_.FeatureName): $($_.State)"})
$guard=Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard -ErrorAction SilentlyContinue
if($guard){$report.deviceGuard=[ordered]@{virtualizationBasedSecurity=$guard.VirtualizationBasedSecurityStatus;servicesRunning=@($guard.SecurityServicesRunning)}}
$report.kernelSettings=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -ErrorAction SilentlyContinue|Select-Object * -ExcludeProperty PS*|Out-String).Trim() -split "`r?`n"
$report.multimedia=(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -ErrorAction SilentlyContinue|Select-Object * -ExcludeProperty PS*|Out-String).Trim() -split "`r?`n"
$report.audioService=@(Get-Process audiodg,svchost -ErrorAction SilentlyContinue|Where-Object{$_.ProcessName -eq 'audiodg'}|ForEach-Object{"audiodg pid $($_.Id) priority $($_.PriorityClass) cpu $([int]$_.CPU) s started $($_.StartTime)"})
$report|ConvertTo-Json -Depth 5
