import subprocess,json,os
from lab import ROOT,request
from android import adb,ADB,PACKAGE,command,await_state
host=json.loads((ROOT.parent/'microphone-vm/session-control/ready.json').read_text(encoding='utf-8-sig'))['host']
if isinstance(host,dict):host=host['value']
request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/wait-apollo.ps1'))
adb('shell','am','force-stop',PACKAGE)
adb('shell','rm','-f','/sdcard/Android/data/'+PACKAGE+'/files/session-state.json','/sdcard/Android/data/'+PACKAGE+'/files/session-command.json')
with (ROOT/'control-instrumentation.log').open('w',encoding='utf-8') as log:
    p=subprocess.Popen([ADB,'-s','emulator-5554','shell','am','instrument','-w','-e','suite','microphone-session','-e','sessionHost',host,PACKAGE+'.test/com.limelight.binding.video.DecoderInstrumentation'],stdout=log,stderr=subprocess.STDOUT)
    try:
        first=await_state(lambda s:s.get('testRun') and s.get('connected') and s.get('recorder') and s.get('videoFramesRendered',0)>0,timeout=int(os.environ.get('SESSION_READY_TIMEOUT','180')))
        print(json.dumps({'fresh_run':first['testRun']}),flush=True)
        subprocess.run([str(ROOT/'.venv/Scripts/python.exe'),str(ROOT/'control-scenarios.py')],cwd=ROOT,check=True)
    finally:command('stop')
