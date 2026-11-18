"""Run only against the owned API 30 emulator and the Release VM laboratory."""
import hashlib,json,shutil,subprocess,time
from lab import ROOT
from android import await_state,adb,state

python=str(ROOT/'.venv/Scripts/python.exe')
ready_path=ROOT.parent/'microphone-vm/session-control/ready.json'
ready=json.loads(ready_path.read_text(encoding='utf-8-sig'))
binary=ROOT.parent/'apollo-microphone/build/microphone-release/sunshine.exe'
if ready.get('build')!='build\\microphone-release':raise RuntimeError('Expected Release Apollo in the VM')
if ready.get('apolloSha256','').lower()!=hashlib.sha256(binary.read_bytes()).hexdigest():raise RuntimeError('VM binary manifest differs from the Release build')
if adb('emu','avd','name').splitlines()[0].strip()!='ApolloMicrophone_API30':raise RuntimeError('Unexpected emulator')

# Preserve the preceding measurements before the existing comparison tools write new ones.
archive=ROOT/'previous-validation'/time.strftime('%Y%m%d-%H%M%S')
archive.mkdir(parents=True,exist_ok=False)
patterns=['comparison-*-api30.json','natural-api30-mode.json','control-results*.json','audio-record-input-api30*.json','speech-*-natural-api30.wav','direct-*.json']
for pattern in patterns:
    for path in ROOT.glob(pattern):
        if path.is_file():shutil.copyfile(path,archive/path.name)
result=dict(started_utc=time.time(),passed=False,route='direct',apollo_sha256=ready['apolloSha256'])
result_path=ROOT/'direct-complete-result.json'
result_path.write_text(json.dumps(result,indent=2))
try:previous_run=state().get('testRun')
except Exception:previous_run=None
route_path=ROOT/'direct-route.json'
if route_path.exists():route_path.unlink()
log=(ROOT/'direct-device-setup.log').open('w',encoding='utf-8')
setup=subprocess.Popen([python,str(ROOT/'prepare-device.py'),'--direct'],cwd=ROOT,stdout=log,stderr=subprocess.STDOUT)
try:
    initial=await_state(lambda s:s.get('testRun') and s.get('testRun')!=previous_run and s.get('phase')=='session' and s.get('connected') and s.get('recorder') and s.get('videoFramesRendered',0)>0 and s.get('microphoneStatusName')=='microphone_on',timeout=300)
    # State is deleted by setup before instrumentation. Ensure a newly written route proof exists.
    if route_path.stat().st_mtime<result['started_utc']:raise RuntimeError('Stale route proof')
    subprocess.run([python,str(ROOT/'natural-api30-validation.py'),'--direct'],cwd=ROOT,check=True)
    forwards=adb('reverse','--list').strip()
    rules=adb('shell','iptables','-t','nat','-S','OUTPUT')
    if forwards or 'DNAT' in rules:raise RuntimeError('A TCP relay appeared during the direct tests')
    result.update(passed=True,finished_utc=time.time(),initial=initial,route_proof=json.loads(route_path.read_text()),
                  comparison=json.loads((ROOT/'comparison-natural-api30.json').read_text()),
                  controls=json.loads((ROOT/'control-results-api30.json').read_text()),
                  final_speech=json.loads((ROOT/'audio-record-input-api30-after-lifecycle.json').read_text()))
    result_path.write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding='utf-8')
    subprocess.run([python,str(ROOT/'cleanup-lab.py'),'--direct'],cwd=ROOT,check=True)
    setup.wait(timeout=30)
    if setup.returncode:raise RuntimeError('Session instrumentation failed after the tests; inspect direct-device-setup.log')
    print(json.dumps(dict(passed=True,route='direct',asr_difference=result['comparison']['asr_difference'])),flush=True)
except Exception as error:
    result.update(passed=False,error=str(error),finished_utc=time.time())
    result_path.write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding='utf-8')
    raise
finally:
    log.close()
