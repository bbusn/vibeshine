import json
from lab import ROOT
from android import adb
host=json.loads((ROOT.parent/'microphone-vm/session-control/ready.json').read_text(encoding='utf-8-sig'))['host']
if isinstance(host,dict):host=host['value']
for target,local in json.loads((ROOT/'http-proxy-ready.json').read_text()).items():
    adb('reverse','tcp:'+target,'tcp:'+str(local))
    adb('shell','iptables','-t','nat','-A','OUTPUT','-d',host,'-p','tcp','--dport',target,'-j','DNAT','--to-destination','127.0.0.1:'+target)
print('API 30 experimental HTTP/TLS-only route configured; microphone UDP remains direct',flush=True)
