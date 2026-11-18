$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
# What the stream lab server answers right now, and whether it is running.
$xml=(& curl.exe --silent --max-time 5 --noproxy '*' 'http://127.0.0.1:47989/serverinfo?uniqueid=0123456789ABCDEF') -join "`n"
$exit=$LASTEXITCODE
$tags=@{}
foreach($name in @('RuntimeBitrate','RuntimeBitrateControl','ApolloMicrophone','appversion','state','ServerCodecModeSupport')) {
    if($xml -match "<$name>([^<]*)</$name>"){$tags[$name]=$Matches[1]}
}
@{curlExit=$exit;bytes=$xml.Length;tags=$tags
  processes=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq 'C:\ApolloMicrophoneTest\apollo\sunshine.exe'|Select-Object Id,StartTime,@{n='CpuSeconds';e={[int]$_.CPU}})
  task=(Get-ScheduledTaskInfo ApolloMicFullSessionServer -ErrorAction SilentlyContinue|Select-Object LastRunTime,LastTaskResult)
  console=@(Get-Content 'C:\ApolloMicrophoneTest\apollo\stream-server-console.log' -Tail 6 -ErrorAction SilentlyContinue|ForEach-Object{[string]$_})}
