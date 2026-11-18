import subprocess,shutil,json,time,sys
from lab import ROOT
from android import await_state,adb
from recording import start,collect
from inject import inject
assert adb('shell','getprop','ro.build.version.sdk').strip()=='30'
ready=await_state(lambda s:s.get('connected') and s.get('recorder') and s.get('microphoneStatusName')=='microphone_on')
print(json.dumps(dict(natural_capture=ready)),flush=True)
if not (ROOT/'control-results-api35.json').exists():shutil.copyfile(ROOT/'control-results.json',ROOT/'control-results-api35.json')
shutil.copyfile(ROOT/'audio-record-input-api30.json',ROOT/'audio-record-input-api30-initial.json')
shutil.copyfile(ROOT/'speech-original.wav',ROOT/'speech-original-natural-api30.wav')
name='natural-api30-'+str(int(time.time()));start(name,55)
inject(str(ROOT/'speech-inject-48k.wav'),enable_gate=False)
collect(name)
shutil.copyfile(ROOT/(name+'.wav'),ROOT/'speech-received-natural-api30.wav')
route='HTTP/TLS, RTSP and all media/control/microphone UDP direct; no TCP relay' if '--direct' in sys.argv else 'HTTP/TLS and RTSP through lab ADB TCP proxies; microphone/video/control UDP direct'
(ROOT/'natural-api30-mode.json').write_text(json.dumps(dict(mode='Human speech injected into emulated HDA microphone; real AudioRecord and production MicrophoneStream/DSP/AMIC UDP, real Game and Apollo Windows capture endpoint',sdk=30,state=ready,recording=name,route=route)))
python=str(ROOT/'.venv/Scripts/python.exe')
subprocess.run([python,str(ROOT/'compare.py'),'--variant','natural-api30'],check=True,cwd=ROOT)
quality=json.loads((ROOT/'comparison-natural-api30.json').read_text(encoding='utf-8'))
received=quality['received']
if (received['rate_hz'],received['channels'],received['subtype'])!=(48000,1,'PCM_16'):raise RuntimeError('Incorrect Windows microphone PCM format')
if quality['asr_difference']['rate']>.05 or received['clipping_samples'] or not -40<quality['aligned_rms_dbfs']<-10:raise RuntimeError('Natural AudioRecord voice fidelity or level failed; files retained')
print('Natural AudioRecord voice fidelity passed; exercising session lifecycle',flush=True)
subprocess.run([python,str(ROOT/'control-scenarios.py')],check=True,cwd=ROOT)
shutil.copyfile(ROOT/'control-results.json',ROOT/'control-results-api30.json')
subprocess.run([python,str(ROOT/'api30-voice-probe.py')],check=True,cwd=ROOT)
probe=json.loads((ROOT/'audio-record-input-api30.json').read_text(encoding='utf-8'))
import re
def words(text):return re.findall(r'\w+',text.casefold(),flags=re.UNICODE)
expected=words(probe['transcript_original']);actual=words(probe['transcript_received'])
row=list(range(len(actual)+1))
for i,word in enumerate(expected,1):
    new=[i]
    for j,other in enumerate(actual,1):new.append(min(row[j]+1,new[-1]+1,row[j-1]+(word!=other)))
    row=new
if not probe['injection_completed'] or not expected or row[-1]/len(expected)>.15 or probe['rms']<.001:raise RuntimeError('Voice after reconnection cycles failed')
shutil.copyfile(ROOT/'audio-record-input-api30.json',ROOT/'audio-record-input-api30-after-lifecycle.json')
print('Natural voice, complete session lifecycle and final speaking probe finished',flush=True)
