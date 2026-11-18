import subprocess,soundfile as sf,json
from lab import ROOT
for name in ['speech-original','speech-inject-48k']:
    x,rate=sf.read(ROOT/(name+'.wav'))
    sf.write(ROOT/(name+'-quiet.wav'),x*.25,rate,subtype='PCM_16')
python=str(ROOT/'.venv/Scripts/python.exe')
for script in ['run-file-session.py','compare.py']:
    subprocess.run([python,str(ROOT/script),'--variant','quiet'],check=True,cwd=ROOT)
metrics=json.loads((ROOT/'comparison-quiet.json').read_text(encoding='utf-8'))
if metrics['asr_difference']['rate']>.05 or metrics['received']['clipping_samples']:
    raise RuntimeError('Quiet voice fidelity check failed; measured audio and transcription are preserved')
