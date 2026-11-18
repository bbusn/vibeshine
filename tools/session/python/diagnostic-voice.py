from lab import ROOT,request
import subprocess,shutil,time
saved=ROOT/('attempt-'+str(int(time.time())));saved.mkdir(exist_ok=True)
for name in ['comparison.json','speech-received.wav','speech-received-aligned.wav','speech-mode.json','pcm-packet-timing.json','microphone-pcm.pcapng']:
    if (ROOT/name).exists():shutil.copyfile(ROOT/name,saved/name)
request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/capture-microphone.ps1'))
try:
    subprocess.run([str(ROOT/'.venv/Scripts/python.exe'),str(ROOT/'run-file-session.py')],check=True,cwd=ROOT)
finally:
    request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/stop-capture-microphone.ps1'))
    request('download',source='C:\\ApolloMicrophoneTest\\microphone-pcm.pcapng',destination=str(ROOT/'microphone-pcm.pcapng'))
print('Speech and PCM packet timing collected',flush=True)
