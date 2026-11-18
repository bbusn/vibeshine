import subprocess,json
from lab import ROOT
python=str(ROOT/'.venv/Scripts/python.exe')
for script in ['diagnostic-voice.py','pcm-pcap.py','compare.py']:
    subprocess.run([python,str(ROOT/script)],check=True,cwd=ROOT)
metrics=json.loads((ROOT/'comparison.json').read_text(encoding='utf-8'))
if metrics['asr_difference']['rate']>.05 or metrics['received']['clipping_samples']:
    raise RuntimeError('Voice fidelity check failed; measured audio and transcription are preserved in comparison.json')
