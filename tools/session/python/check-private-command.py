import time,subprocess,json
from lab import ROOT
from android import adb,ADB,PACKAGE,await_state,command
until=time.monotonic()+300
while time.monotonic()<until:
    try:
        if adb('shell','getprop','sys.boot_completed').strip()=='1':break
    except Exception:pass
    time.sleep(1)
else:raise RuntimeError('Lab emulator did not boot')
adb('root');time.sleep(2);adb('wait-for-device')
apk=ROOT.parent/'moonlight-microphone/app/build/outputs/apk/androidTest/nonRoot/debug/app-nonRoot-debug-androidTest.apk'
adb('install','-r',str(apk))
adb('shell','rm','-f','/sdcard/Android/data/'+PACKAGE+'/files/session-state.json')
p=subprocess.Popen([ADB,'-s','emulator-5554','shell','am','instrument','-w','-e','suite','microphone-command-inbox',PACKAGE+'.test/com.limelight.binding.video.DecoderInstrumentation'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
try:
    await_state(lambda s:s.get('phase')=='command-inbox-ready',timeout=45)
    command('storage-probe')
    log=p.communicate(timeout=40)[0]
    if 'PASS: app-owned private command inbox readable on Android.' not in log:raise RuntimeError(log)
    (ROOT/'private-command-check.json').write_text(json.dumps(dict(passed=True,sdk=30,result=log)),encoding='utf-8')
    print(log,flush=True)
finally:adb('emu','kill')
