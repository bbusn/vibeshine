import json,time,threading,traceback
from lab import ROOT,request
from android import state,command,await_state,adb
events=[]
def note(name,**data):
    event=dict(name=name,utc=time.time(),**data);events.append(event)
    (ROOT/'control-results.json').write_text(json.dumps(events,ensure_ascii=False,indent=2),encoding='utf-8')
    print(json.dumps(event),flush=True)
def ready(timeout=60):return await_state(lambda s:s.get('connected') and s.get('recorder') and s.get('videoFramesRendered',0)>0 and s.get('microphoneStatusName')=='microphone_on',timeout=timeout)
def resume():
    before=state();command('resume')
    return await_state(lambda s:s.get('starts',0)>before['starts'] and s.get('connected') and s.get('recorder') and s.get('videoFramesRendered',0)>0 and s.get('microphoneStatusName')=='microphone_on',timeout=60)
try:
    first=ready(180);note('initial-automatic-capture',state=first)
    command('off');off=await_state(lambda s:s.get('connected') and not s.get('microphoneEnabled') and not s.get('recorder'))
    note('floating-off-releases-capture',state=off)
    command('on');note('floating-on-recaptures',state=ready())
    history=[];stop=threading.Event()
    def poll():
        while not stop.is_set():
            try:history.append(dict(t=time.time(),**state()))
            except Exception:pass
            time.sleep(.2)
    t=threading.Thread(target=poll);t.start()
    request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/cut-microphone.ps1'))
    restored=ready();time.sleep(1);stop.set();t.join()
    assert history and all(s.get('connected') for s in history)
    assert any(s.get('microphoneStatusName')!='microphone_on' for s in history),'Outage was not observed'
    note('microphone-network-outage-auto-recovery',state=restored,history=history)
    old=state()['microphoneTokenHash'];command('disconnect');await_state(lambda s:s.get('finishing') and not s.get('connected') and not s.get('recorder'))
    note('session-stopped-capture-released',state=state())
    s=resume();assert old!=s['microphoneTokenHash'];note('resume-new-microphone-token',state=s)
    command('off');await_state(lambda s:not s.get('recorder'))
    command('disconnect');await_state(lambda s:s.get('finishing'));before=state();command('resume')
    s=await_state(lambda s:s.get('starts',0)>before['starts'] and s.get('connected') and not s.get('microphoneEnabled') and not s.get('recorder'),timeout=60)
    note('disabled-preference-survives-resume',state=s)
    command('on');ready()
    history=[];stop.clear();t=threading.Thread(target=poll);t.start()
    request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/cut-session.ps1'))
    await_state(lambda s:not s.get('connected'),timeout=45);stop.set();t.join()
    note('full-network-cut-detected',state=state(),history=history)
    note('reconnected-after-full-outage',state=resume())
    for n in range(3):
        old=state()['microphoneTokenHash'];command('disconnect');await_state(lambda s:s.get('finishing'))
        s=resume();assert old!=s['microphoneTokenHash'];note('reconnect-cycle-'+str(n+1),state=s)
    note('complete',passed=True)
except Exception as error:
    note('failed',error=str(error),trace=traceback.format_exc());raise
