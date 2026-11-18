import subprocess,time,json,shutil,argparse
from lab import ROOT,request
from android import adb,ADB,PACKAGE,state,command,await_state
from recording import start,collect
repo=ROOT.parent/'moonlight-microphone'
parser=argparse.ArgumentParser();parser.add_argument('--variant',choices=['normal','quiet'],default='normal');args=parser.parse_args()
suffix='' if args.variant=='normal' else '-quiet'
ready_host=json.loads((ROOT.parent/'microphone-vm/session-control/ready.json').read_text(encoding='utf-8-sig'))['host']
host=ready_host.get('value') if isinstance(ready_host,dict) else ready_host
request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/wait-apollo.ps1'))
adb('shell','am','force-stop',PACKAGE)
adb('shell','rm','-f','/sdcard/Android/data/'+PACKAGE+'/files/session-state.json','/sdcard/Android/data/'+PACKAGE+'/files/session-command.json')
log=(ROOT/'file-session-instrumentation.log').open('w',encoding='utf-8')
p=subprocess.Popen([ADB,'-s','emulator-5554','shell','am','instrument','-w','-e','suite','microphone-session','-e','sessionHost',host,PACKAGE+'.test/com.limelight.binding.video.DecoderInstrumentation'],stdout=log,stderr=subprocess.STDOUT)
try:
    ready=await_state(lambda s:s.get('testRun') and s.get('connected') and s.get('recorder') and s.get('videoFramesRendered',0)>0,timeout=180)
    run=ready['testRun'];print(json.dumps({'fresh_run':run,'ready':ready}),flush=True)
    command('off')
    await_state(lambda s:s.get('testRun')==run and s.get('connected') and not s.get('microphoneEnabled') and not s.get('recorder'))
    adb('push',str(ROOT/('speech-inject-48k'+suffix+'.wav')),'/sdcard/Android/data/'+PACKAGE+'/files/speech-input.wav')
    name='speech-file-'+str(int(time.time()))
    start(name,52);command('speech-file')
    beginning=await_state(lambda s:s.get('testRun')==run and s.get('phase') in ['speech-file-start','speech-file-complete'],timeout=8)
    print(json.dumps({'file_transmission_started':beginning}),flush=True)
    result=await_state(lambda s:s.get('testRun')==run and s.get('phase')=='speech-file-complete',timeout=60)
    time.sleep(9);collect(name)
    shutil.copyfile(ROOT/(name+'.wav'),ROOT/('speech-received'+suffix+'.wav'))
    (ROOT/('speech-mode'+suffix+'.json')).write_text(json.dumps(dict(mode='Android WAV fixture through production DSP/session UDP/Windows endpoint; AudioRecord speech NOT validated',state=result)))
    print(json.dumps({'file_voice_received':result}),flush=True)
finally:
    try:command('stop')
    except Exception:pass
