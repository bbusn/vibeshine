import hashlib
import json
import os
import io
from pathlib import Path
import requests
import numpy as np
import soundfile as sf
from scipy.signal import resample_poly

ROOT = Path(__file__).resolve().parent
os.environ['HF_HOME'] = str(ROOT / 'huggingface')
os.environ['HF_HUB_DISABLE_IMPLICIT_TOKEN'] = '1'
import pyarrow.parquet as pq
parquet = ROOT/'fleurs-fr-test.parquet'
if not parquet.exists():
    url='https://huggingface.co/datasets/google/fleurs/resolve/1c554f2980b8682bdf933757aece76b376565ef4/fr_fr/test-00000-of-00001.parquet'
    with requests.get(url,stream=True,timeout=120) as response:
        response.raise_for_status()
        with parquet.with_suffix('.tmp').open('wb') as target:
            for chunk in response.iter_content(1024*1024): target.write(chunk)
    parquet.with_suffix('.tmp').rename(parquet)
rows = pq.ParquetFile(parquet).read_row_group(0).slice(0,3).to_pylist()
pieces = []
metadata = []
for index, row in enumerate(rows):
    audio = row['audio']['bytes']
    path = ROOT / f'fleurs-fr-{index}.wav'
    path.write_bytes(audio)
    signal, rate = sf.read(path, dtype='float64', always_2d=True)
    mono = signal.mean(axis=1)
    if rate != 16000:
        import math
        divisor = math.gcd(rate,16000)
        mono = resample_poly(mono,16000//divisor,rate//divisor)
    # Public FLEURS clips have very different recording gains (one is -62 dBFS).
    # Construct a documented, intelligible reference at a consistent voice level.
    source_rms=float(np.sqrt(np.mean(mono*mono)))
    gain=min(.06/max(source_rms,1e-12),.9/max(float(np.max(np.abs(mono))),1e-12))
    mono*=gain
    pieces.extend([mono,np.zeros(16000//2)])
    metadata.append({'row':index,'reference':row.get('raw_transcription',row['transcription']),
        'rate':rate,'channels':signal.shape[1],'frames':len(signal),
        'source_rms_dbfs':20*np.log10(max(source_rms,1e-12)),'reference_gain_db':20*np.log10(gain),
        'sha256':hashlib.sha256(audio).hexdigest()})
original = np.concatenate(pieces)
sf.write(ROOT/'speech-original.wav',original,16000,subtype='PCM_16')
sf.write(ROOT/'speech-inject-48k.wav',resample_poly(original,3,1),48000,subtype='PCM_16')
(ROOT/'source.json').write_text(json.dumps({
    'dataset':'google/fleurs','config':'fr_fr','split':'test',
    'source':'https://huggingface.co/datasets/google/fleurs','license':'CC-BY-4.0',
    'attribution':'Google FLEURS dataset contributors','clips':metadata,
    'duration_seconds':len(original)/16000
},ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps({'speech_seconds':len(original)/16000,'clips':len(metadata)},ensure_ascii=False),flush=True)
from faster_whisper import WhisperModel
model=WhisperModel('small',device='cpu',compute_type='int8',cpu_threads=8,download_root=str(ROOT/'models'))
segments,info=model.transcribe(original.astype(np.float32),language='fr',beam_size=5,temperature=0,condition_on_previous_text=False)
text=' '.join(segment.text.strip() for segment in segments)
(ROOT/'original-transcription.json').write_text(json.dumps({'model':'Systran/faster-whisper-small','language':info.language,'text':text},ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps({'original_transcription':text},ensure_ascii=False),flush=True)
