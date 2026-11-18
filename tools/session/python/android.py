import json,subprocess,time
from pathlib import Path
ADB=str(Path.home()/'AppData/Local/Android/Sdk/platform-tools/adb.exe')
PACKAGE='com.limelight.microphone.debug'
DIRECTORY='/sdcard/Android/data/'+PACKAGE+'/files/'
def adb(*args):
    p=subprocess.run([ADB,'-s','emulator-5554',*args],capture_output=True,text=True,timeout=20,encoding='utf-8',errors='replace')
    if p.returncode:raise RuntimeError(p.stderr)
    return p.stdout
def state():return json.loads(adb('shell','cat',DIRECTORY+'session-state.json'))
def command(action):
    p=Path(__file__).parent/'command.json';p.write_text(json.dumps(dict(id=time.time_ns()//1000000,action=action)))
    staged='/data/local/tmp/apollo-mic-session-command.json'
    adb('push',str(p),staged)
    adb('shell','chmod','644',staged)
    adb('shell','run-as',PACKAGE,'cp',staged,'files/session-command.tmp')
    adb('shell','run-as',PACKAGE,'mv','files/session-command.tmp','files/session-command.json')
    adb('shell','rm','-f',staged)
def await_state(predicate,timeout=40):
    end=time.monotonic()+timeout
    last=None
    while time.monotonic()<end:
        try:
            last=state()
            if predicate(last):return last
        except (RuntimeError,json.JSONDecodeError):pass
        time.sleep(.5)
    raise TimeoutError(last)
if __name__=='__main__':
    import sys
    if len(sys.argv)>1:command(sys.argv[1]);time.sleep(2)
    print(json.dumps(state()))
