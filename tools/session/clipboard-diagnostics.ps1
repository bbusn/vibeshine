$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable clipboard test VM only'}
@{process=@(Get-CimInstance Win32_Process -Filter "Name='sunshine.exe'"|Select-Object ProcessId,SessionId,ExecutablePath,CommandLine);logs=@(Get-ChildItem C:\ApolloMicrophoneTest\apollo -Recurse -Filter '*.log'|Sort-Object LastWriteTime -Descending|Select-Object -First 4 FullName,LastWriteTime,Length)}
$path=(Get-ChildItem C:\ApolloMicrophoneTest\apollo -Recurse -Filter '*.log'|Where-Object Length -gt 0|Sort-Object LastWriteTime -Descending|Select-Object -First 1).FullName
$stream=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
try {
    $size=[int][Math]::Min(20000,$stream.Length)
    $null=$stream.Seek(-$size,[IO.SeekOrigin]::End)
    $bytes=New-Object byte[] $size
    $count=$stream.Read($bytes,0,$size)
    @([Text.Encoding]::UTF8.GetString($bytes,0,$count) -split "`n"|Where-Object {$_ -match 'Error:|Warning:|CLIENT|Launching|Executing|DISPLAY|display' -and $_ -notmatch 'token|rikey|keyid|uniqueid|password'}|Select-Object -Last 35)
}finally{$stream.Dispose()}
