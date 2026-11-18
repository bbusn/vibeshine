import subprocess
from lab import ROOT
python=str(ROOT/'.venv/Scripts/python.exe')
for script in ['run-controls.py','final-voice.py','quiet-voice.py','publish-validation.py']:
    print('Verification step: '+script,flush=True)
    subprocess.run([python,str(ROOT/script)],check=True,cwd=ROOT)
