import subprocess
from lab import ROOT
python=str(ROOT/'.venv/Scripts/python.exe')
for script in ['final-voice.py','quiet-voice.py','publish-validation.py']:
    print('Fresh emulator validation: '+script,flush=True)
    subprocess.run([python,str(ROOT/script)],check=True,cwd=ROOT)
