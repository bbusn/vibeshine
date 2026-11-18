param($Installation,$Backup,$Repository)
$ErrorActionPreference='Stop'
$processes=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -EQ "$Installation\sunshine.exe")
$log=Get-ChildItem 'C:\ProgramData\Vibeshine\Logs' -Filter 'sunshine-service*.log' -ErrorAction SilentlyContinue|Sort-Object LastWriteTime -Descending|Select-Object -First 1
$tail=@()
if($log){
  # Snapshot a bounded byte range and return plain strings. Serializing the
  # extended PSDrive metadata on Get-Content strings can exhaust memory.
  $stream=[IO.File]::Open($log.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
  try{
    $length=[int][Math]::Min(65536,$stream.Length)
    $null=$stream.Seek(-$length,[IO.SeekOrigin]::End)
    $buffer=New-Object byte[] $length
    $read=$stream.Read($buffer,0,$length)
    $tail=@([Text.Encoding]::UTF8.GetString($buffer,0,$read) -split "`n"|Where-Object {$_ -match 'Error:|Fatal:|CLIENT|encoder|display|VIRTUAL|Sudo|driver'}|Select-Object -Last 40)
  }finally{$stream.Dispose()}
}
@{service=(Get-Service SunshineService).Status.ToString();processes=@($processes|Select-Object Id,SessionId);listeners=@($processes|ForEach-Object {Get-NetTCPConnection -OwningProcess $_.Id -State Listen -ErrorAction SilentlyContinue|Select-Object LocalAddress,LocalPort});log=if($log){$log.FullName};errors=$tail}
