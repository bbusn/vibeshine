$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned guest only'}
@(Get-Process -Id 5616,6520 -ErrorAction SilentlyContinue|ForEach-Object{@{id=$_.Id;name=$_.ProcessName;path=$_.Path;session=$_.SessionId;title=[string]$_.MainWindowTitle}})
