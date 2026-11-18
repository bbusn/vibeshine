param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$vm=Get-VM -Name ApolloMicrophone-Test
$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$root=Join-Path (Split-Path -Parent $repo) 'microphone-speech'
$result=@{name=$vm.Name;state=$vm.State.ToString();status=$vm.Status;id=$vm.Id.ToString();uptime=$vm.Uptime.TotalSeconds;cpu=$vm.CPUUsage;memory=$vm.MemoryAssigned;workers=@(Get-CimInstance Win32_Process -Filter "Name='vmwp.exe'"|Where-Object {$_.CommandLine -match [regex]::Escape($vm.Id.ToString())}|Select-Object ProcessId,CreationDate)}
$result|ConvertTo-Json -Depth 3|Set-Content "$root\lab-shutdown-state.json" -Encoding UTF8
$result
