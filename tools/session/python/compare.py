import json,unicodedata,re,hashlib,math,argparse
from pathlib import Path
import numpy as np,soundfile as sf
from scipy.signal import resample_poly,correlate,correlation_lags
ROOT=Path(__file__).resolve().parent
parser=argparse.ArgumentParser();parser.add_argument('--variant',choices=['normal','quiet','natural-api30'],default='normal');args=parser.parse_args()
suffix='' if args.variant=='normal' else '-'+args.variant
def db(v):return float(20*np.log10(max(float(v),1e-12)))
def words(text):
    text=unicodedata.normalize('NFKD',text.lower())
    return re.findall(r'[a-z0-9]+',''.join(c for c in text if not unicodedata.combining(c)))
def wer(a,b):
    a,b=words(a),words(b);row=list(range(len(b)+1))
    for i,x in enumerate(a):
        new=[i+1]
        for j,y in enumerate(b):new.append(min(new[-1]+1,row[j+1]+1,row[j]+(x!=y)))
        row=new
    return dict(errors=row[-1],reference_words=len(a),rate=row[-1]/max(1,len(a)))
def describe(path):
    info=sf.info(path);x,rate=sf.read(path,always_2d=True)
    return x[:,0],rate,dict(rate_hz=rate,channels=info.channels,subtype=info.subtype,duration_seconds=info.duration,
        rms_dbfs=db(np.sqrt(np.mean(x*x))),peak_dbfs=db(np.max(np.abs(x))),dc=float(np.mean(x)),
        clipping_samples=int(np.count_nonzero(np.abs(x)>=32767/32768)),sha256=hashlib.sha256(path.read_bytes()).hexdigest())
source,sr,sm=describe(ROOT/('speech-original'+suffix+'.wav'))
received,rr,rm=describe(ROOT/('speech-received'+suffix+'.wav'))
assert rr==48000 and rm['channels']==1 and rm['subtype']=='PCM_16'
reference=resample_poly(source,3,1)
# Correlate at 4 kHz first, then refine the lag over a 100 ms search window.
x=reference[::12];y=received[::12]
c=correlate(y,x,mode='full',method='fft');lags=correlation_lags(len(y),len(x))
lag=int(lags[int(np.argmax(c))])*12
lo=max(0,lag-2400);hi=min(len(received),lag+len(reference)+2400)
c=correlate(received[lo:hi],reference,mode='valid',method='fft');lag=lo+int(np.argmax(c))
aligned=received[lag:lag+len(reference)]
if len(aligned)!=len(reference):raise RuntimeError('Truncated voice recording')
sf.write(ROOT/('speech-received-aligned'+suffix+'.wav'),aligned,48000,subtype='PCM_16')
n=(len(reference)//480)*480
a=reference[:n].reshape(-1,480);b=aligned[:n].reshape(-1,480)
ar=np.sqrt(np.mean(a*a,axis=1));br=np.sqrt(np.mean(b*b,axis=1));voice=ar>.008
ratio=br[voice]/ar[voice]
metrics=dict(source=sm,received=rm,alignment_offset_seconds=lag/rr,
    aligned_rms_dbfs=db(np.sqrt(np.mean(aligned*aligned))),
    voiced_gain_db_median=db(np.median(ratio)),voiced_gain_db_p10=db(np.quantile(ratio,.1)),voiced_gain_db_p90=db(np.quantile(ratio,.9)),
    waveform_correlation=float(np.corrcoef(reference,aligned)[0,1]),
    voiced_frames=int(voice.sum()),voice_frames_below_minus40_dbfs=int(np.count_nonzero(br[voice]<.01)),
    voice_frames_below_20percent_input=int(np.count_nonzero(ratio<.2)),
    silence_rms_dbfs=db(np.sqrt(np.mean(received[:max(480,lag-4800)]**2))))
print(json.dumps(metrics),flush=True)
from faster_whisper import WhisperModel
model=WhisperModel('small',device='cpu',compute_type='int8',cpu_threads=8,download_root=str(ROOT/'models'))
def transcript(signal):
    segments,_=model.transcribe(signal.astype(np.float32),language='fr',beam_size=5,temperature=0,condition_on_previous_text=False)
    return ' '.join(s.text.strip() for s in segments)
before=transcript(source);after=transcript(resample_poly(aligned,1,3))
truth=' '.join(x['reference'] for x in json.loads((ROOT/'source.json').read_text(encoding='utf-8'))['clips'])
metrics.update(model='Systran/faster-whisper-small',language='fr',transcription_original=before,transcription_received=after,reference=truth,
    asr_difference=wer(before,after),source_reference_wer=wer(truth,before),received_reference_wer=wer(truth,after))
(ROOT/('comparison'+suffix+'.json')).write_text(json.dumps(metrics,ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps({k:metrics[k] for k in ['asr_difference','source_reference_wer','received_reference_wer','transcription_received']},ensure_ascii=False),flush=True)
