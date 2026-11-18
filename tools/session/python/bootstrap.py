from android import adb,state,ADB,PACKAGE
from lab import request,ROOT
import subprocess,time,json
instrument=PACKAGE+'.test/com.limelight.binding.video.DecoderInstrumentation'
host=json.loads((ROOT.parent/'microphone-vm/session-control/ready.json').read_text(encoding='utf-8-sig'))['host']
if isinstance(host,dict):host=host['value']
adb('shell','rm','-f','/sdcard/Android/data/'+PACKAGE+'/files/session-state.json','/sdcard/Android/data/'+PACKAGE+'/files/session-command.json')
with (ROOT/'session-instrumentation.log').open('w',encoding='utf-8') as log:
    p=subprocess.Popen([ADB,'-s','emulator-5554','shell','am','instrument','-w','-e','suite','microphone-session','-e','sessionHost',host,instrument],stdout=log,stderr=subprocess.STDOUT)
    start=time.monotonic();last_pin=0;ready=False
    while p.poll() is None:
        try:s=state()
        except Exception:s={}
        if s.get('phase')=='pairing' and time.monotonic()-last_pin>4:
            request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/pin.ps1'))
            last_pin=time.monotonic()
        if s.get('connected') and not ready:
            print(json.dumps({'session_ready':s}),flush=True);ready=True
        if not ready and time.monotonic()-start>300:
            print(json.dumps({'not_ready':s}),flush=True);p.terminate();raise RuntimeError('Real Game session did not connect')
        time.sleep(.5)
    print((ROOT/'session-instrumentation.log').read_text(),flush=True)
    if p.returncode or not ready:raise RuntimeError('Instrumentation ended without a ready Game session, exit '+str(p.returncode))
