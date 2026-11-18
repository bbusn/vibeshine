$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
# Returns the server log lines the stream performance checks assert on.
# The server's console output: the complete log, whatever log_path resolves to.
$log='C:\ApolloMicrophoneTest\apollo\stream-server-console.log'
$patterns='Video loss|Quality cap|Encoded size changes|Adaptive resolution|Requested frame rate|maxFPS|framerate|[Ff]rame rate|Adaptive video FEC|Adaptive video pacing|runtime bitrate|Runtime bitrate|Creating encoder|Minimum FPS target|CLIENT CONNECTED|CLIENT DISCONNECTED|Fatal|Error:|Opus initialized|Display refresh rate|Capture format|rfi request|type \[IDX_REQUEST_IDR_FRAME\]|Key frame request held|Received a file|File transfer from'
$lines=@()
if(Test-Path $log){
    $lines=@(Select-String -LiteralPath $log -Pattern $patterns|ForEach-Object{[string]$_.Line}|Select-Object -Last 1500)
}
# The unfiltered end of the log says why a session that never started did not.
$tail=@()
if(Test-Path $log){$tail=@(Get-Content -LiteralPath $log -Tail 260|Where-Object{$_ -notmatch 'type \[IDX_'}|ForEach-Object{[string]$_})}
@{lines=$lines;tail=$tail;bytes=if(Test-Path $log){(Get-Item $log).Length}else{0};running=@(Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -eq 'C:\ApolloMicrophoneTest\apollo\sunshine.exe').Count}
