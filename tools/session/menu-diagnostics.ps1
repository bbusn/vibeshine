$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Owned guest only'}
$root='C:\ApolloMicrophoneTest\apollo'
function Tail([string]$path){
 if(!(Test-Path -LiteralPath $path)){return 'missing'}
 $stream=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
 try{$size=[int][Math]::Min(5000,$stream.Length);$stream.Seek(-$size,[IO.SeekOrigin]::End)|Out-Null;$bytes=New-Object byte[] $size;$count=$stream.Read($bytes,0,$size);return [Text.Encoding]::UTF8.GetString($bytes,0,$count)}finally{$stream.Dispose()}
}
@{service=[string](Get-Service SunshineService).Status;process=@(Get-CimInstance Win32_Process -Filter "Name='sunshine.exe'"|Where-Object ExecutablePath -eq "$root\sunshine.exe"|ForEach-Object {@{id=$_.ProcessId;session=$_.SessionId;command=[string]$_.CommandLine}});logs=@(Get-ChildItem -LiteralPath $root -Recurse -Filter '*.log'|Sort-Object LastWriteTime -Descending|Select-Object -First 2|ForEach-Object{@{path=$_.FullName;date=$_.LastWriteTime.ToString('o');text=(Tail $_.FullName)}})}
