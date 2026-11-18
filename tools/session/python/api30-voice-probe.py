import time,json
import numpy as np,soundfile as sf
from scipy.signal import resample_poly
from lab import ROOT
from android import await_state,adb
from recording import start,collect
from inject import inject
assert adb('shell','getprop','ro.build.version.sdk').strip()=='30'
ready=await_state(lambda s:s.get('connected') and s.get('recorder') and s.get('microphoneStatusName')=='microphone_on',timeout=180)
print(json.dumps(dict(ready=ready)),flush=True)
x,rate=sf.read(ROOT/'speech-inject-48k.wav',dtype='int16');short=ROOT/'api30-short.wav'
sf.write(short,x[12*rate:18*rate],rate,subtype='PCM_16')
name='api30-probe-'+str(int(time.time()));start(name,16)
error=None
try:inject(str(short),lead=2,tail=2,enable_gate=False)
except Exception as failure:error=str(failure);print(error,flush=True)
collect(name)
y,rate=sf.read(ROOT/(name+'.wav'))
result=dict(recording=name,injection_completed=error is None,error=error,rms=float(np.sqrt(np.mean(y*y))),peak=float(np.max(np.abs(y))))
print(json.dumps(result),flush=True)
from faster_whisper import WhisperModel
model=WhisperModel('small',device='cpu',compute_type='int8',cpu_threads=8,download_root=str(ROOT/'models'))
for key,path in [('original',short),('received',ROOT/(name+'.wav'))]:
    a,r=sf.read(path);a=resample_poly(a,16000,r)
    segments,_=model.transcribe(a.astype(np.float32),language='fr',beam_size=5,temperature=0,condition_on_previous_text=False)
    result['transcript_'+key]=' '.join(s.text.strip() for s in segments)
(ROOT/'audio-record-input-api30.json').write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps(result,ensure_ascii=False),flush=True)
