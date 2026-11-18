import subprocess,time
from lab import ROOT
from android import await_state
await_state(lambda s:s.get('phase')=='session' and s.get('connected') and s.get('recorder') and s.get('microphoneStatusName')=='microphone_on',timeout=300)
python=str(ROOT/'.venv/Scripts/python.exe')
for script in ['natural-api30-validation.py','publish-natural-validation.py','cleanup-lab.py']:
    print('Final complete validation: '+script,flush=True)
    subprocess.run([python,str(ROOT/script)],cwd=ROOT,check=True)
