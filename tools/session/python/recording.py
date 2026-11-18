import json,time
from pathlib import Path
from lab import request,ROOT
def start(name,seconds):
    settings=ROOT/'record-settings.json'
    settings.write_text(json.dumps(dict(name=name,seconds=seconds)))
    request('upload',source=str(settings),destination='C:\\ApolloMicrophoneTest\\record-settings.json')
    return request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/record.ps1'))
def collect(name):
    request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/wait-recording.ps1'))
    for suffix in ['.wav','.log','-error.log']:
        request('download',source='C:\\ApolloMicrophoneTest\\'+name+suffix,destination=str(ROOT/(name+suffix)))

