$ErrorActionPreference='Stop'
& pktmon filter add ApolloMicSessionRTSP -t TCP -p 48010
& pktmon start --capture --pkt-size 0 --file-name C:\ApolloMicrophoneTest\rtsp.etl
if($LASTEXITCODE){throw 'RTSP packet capture could not start'}
'Lab RTSP packet capture started'
