import subprocess,time,json,sys
from lab import ROOT,request
from android import adb,ADB,PACKAGE
until=time.monotonic()+300
while time.monotonic()<until:
    try:
        if adb('shell','getprop','sys.boot_completed').strip()=='1':break
    except Exception:pass
    time.sleep(2)
else:raise TimeoutError('Android boot')
if '--direct' in sys.argv:
    if '--rtsp-adb' in sys.argv or '--http-adb' in sys.argv:raise ValueError('Direct tests must not enable TCP relays')
    avd=adb('emu','avd','name').splitlines()[0].strip()
    if avd!='ApolloMicrophone_API30':raise RuntimeError('Unexpected emulator; refusing to root it')
    adb('root');time.sleep(2);adb('wait-for-device')
    forwards=adb('reverse','--list').strip()
    rules=adb('shell','iptables','-t','nat','-S','OUTPUT')
    if forwards or 'DNAT' in rules:raise RuntimeError('Direct test requires an emulator without ADB reverse or DNAT routes')
    route=dict(mode='direct',avd=avd,adb_reverse=forwards,nat_output=rules,ports=[47984,47989,48010])
    (ROOT/'direct-route.json').write_text(json.dumps(route,indent=2),encoding='utf-8')
    print('Direct connections verified: no ADB reverse and no DNAT route',flush=True)
if '--rtsp-adb' in sys.argv:
    ready=json.loads((ROOT.parent/'microphone-vm/session-control/ready.json').read_text(encoding='utf-8-sig'))['host']
    if isinstance(ready,dict):ready=ready['value']
    proxy=json.loads((ROOT/'proxy-ready.json').read_text())
    adb('root');time.sleep(2)
    adb('wait-for-device')
    adb('reverse','tcp:48010','tcp:'+str(proxy['port']))
    adb('shell','iptables','-t','nat','-A','OUTPUT','-d',ready,'-p','tcp','--dport','48010','-j','DNAT','--to-destination','127.0.0.1:48010')
    print('Lab RTSP-only route through ADB configured; media UDP remains direct',flush=True)
adb('shell','am','force-stop',PACKAGE)
repo=ROOT.parent/'moonlight-microphone'
for apk in [repo/'app/build/outputs/apk/nonRoot/debug/app-nonRoot-debug.apk',repo/'app/build/outputs/apk/androidTest/nonRoot/debug/app-nonRoot-debug-androidTest.apk']:
    p=subprocess.run([ADB,'-s','emulator-5554','install','-r',str(apk)],capture_output=True,text=True,timeout=60)
    if p.returncode:raise RuntimeError(p.stdout+p.stderr)
adb('shell','wm','dismiss-keyguard')
adb('shell','pm','grant',PACKAGE,'android.permission.RECORD_AUDIO')
print(adb('shell','cmd','package','compile','-m','speed','-f',PACKAGE+'.test'),flush=True)
adb('emu','avd','hostmicoff')
print('Android test APKs installed, physical host audio disabled',flush=True)
if '--http-adb' in sys.argv:subprocess.run([str(ROOT/'.venv/Scripts/python.exe'),str(ROOT/'setup-http-route.py')],check=True,cwd=ROOT)
request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/wait-apollo.ps1'))
subprocess.run([str(ROOT/'.venv/Scripts/python.exe'),str(ROOT/'bootstrap.py')],check=True,cwd=ROOT)
