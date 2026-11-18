$ErrorActionPreference='Stop'
& pktmon filter add ApolloMicSessionPCM -t UDP -p 48000 | Out-Null
& pktmon start --capture --pkt-size 0 --file-name C:\ApolloMicrophoneTest\microphone-pcm.etl | Out-Null
if($LASTEXITCODE){throw 'PCM packet capture could not start'}
'Lab microphone packet capture started'
