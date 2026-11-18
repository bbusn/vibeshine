import json, time, argparse
from pathlib import Path
ROOT=Path(__file__).resolve().parent
QUEUE=ROOT.parent/'microphone-vm'/'session-control'
def request(operation, **kwargs):
    name=str(time.time_ns())
    temp=QUEUE/(name+'.tmp')
    temp.write_text(json.dumps(dict(operation=operation,**kwargs)),encoding='utf-8')
    temp.rename(QUEUE/(name+'.request.json'))
    result=QUEUE/(name+'.result.json')
    deadline=time.monotonic()+300
    while not result.exists():
        if time.monotonic()>deadline: raise TimeoutError(name)
        time.sleep(.2)
    value=json.loads(result.read_text(encoding='utf-8-sig'))
    if not value.get('ok'): raise RuntimeError(value)
    return value
if __name__=='__main__':
    p=argparse.ArgumentParser(); p.add_argument('operation'); p.add_argument('args',nargs='*'); a=p.parse_args()
    params=dict(x.split('=',1) for x in a.args)
    result=request(a.operation,**params)
    print(json.dumps(result,ensure_ascii=False))
