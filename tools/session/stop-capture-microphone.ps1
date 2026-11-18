& pktmon stop | Out-Null
& pktmon etl2pcap C:\ApolloMicrophoneTest\microphone-pcm.etl --out C:\ApolloMicrophoneTest\microphone-pcm.pcapng | Out-Null
& pktmon filter remove ApolloMicSessionPCM | Out-Null
'Lab PCM capture saved'
