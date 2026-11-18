import subprocess,json,shutil,os
from lab import ROOT
from android import adb
ready=json.loads((ROOT.parent/'microphone-vm/session-control/ready.json').read_text(encoding='utf-8-sig'))['host']
host=ready.get('value') if isinstance(ready,dict) else ready
port=json.loads((ROOT/'proxy-ready.json').read_text())['port']
shutil.copyfile(ROOT/'control-results.json',ROOT/'control-results-proxy.json')
rule=['-t','nat','-D','OUTPUT','-d',host,'-p','tcp','--dport','48010','-j','DNAT','--to-destination','127.0.0.1:48010']
mapping=adb('reverse','--list')
if not any(row.split()[-2:]==['tcp:48010','tcp:'+str(port)] for row in mapping.splitlines()):raise RuntimeError('Expected owned test reverse mapping')
adb('shell','iptables',*rule);adb('reverse','--remove','tcp:48010')
try:
    (ROOT/'control-results.json').unlink()
    result=subprocess.run([str(ROOT/'.venv/Scripts/python.exe'),str(ROOT/'run-controls.py')],cwd=ROOT,env={**os.environ,'SESSION_READY_TIMEOUT':'60'})
    if (ROOT/'control-results.json').exists():shutil.copyfile(ROOT/'control-results.json',ROOT/'control-results-direct.json')
    (ROOT/'direct-session-result.json').write_text(json.dumps(dict(passed=result.returncode==0,exit_code=result.returncode,route='Direct HTTP/RTSP/TCP and video/control/microphone UDP; no ADB proxy')))
    print((ROOT/'direct-session-result.json').read_text(),flush=True)
finally:
    adb('reverse','tcp:48010','tcp:'+str(port));rule[2]='-A';adb('shell','iptables',*rule)
    shutil.copyfile(ROOT/'control-results-proxy.json',ROOT/'control-results.json')
