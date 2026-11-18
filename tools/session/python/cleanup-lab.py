import json,time,ipaddress,sys
from lab import ROOT,request
from android import adb,command
ready=json.loads((ROOT.parent/'microphone-vm/session-control/ready.json').read_text(encoding='utf-8-sig'))
host=ready['host'];host=host.get('value') if isinstance(host,dict) else host
ipaddress.IPv4Address(host)
direct='--direct' in sys.argv
proxy=None if direct else json.loads((ROOT/'proxy-ready.json').read_text())
result={}
avd=adb('emu','avd','name').splitlines()[0].strip()
if avd!='ApolloMicrophone_API30':raise RuntimeError('Unexpected final emulator; refusing to stop it')
try:command('stop');time.sleep(2)
except Exception as error:result['stop_command_error']=str(error)
adb('shell','am','force-stop','com.limelight.microphone.debug')
adb('emu','avd','hostmicoff')
rule=['-t','nat','-D','OUTPUT','-d',host,'-p','tcp','--dport','48010','-j','DNAT','--to-destination','127.0.0.1:48010']
if not direct:
    adb('shell','iptables',*rule);result['own_emulator_dnat_removed']=True
mapping=adb('reverse','--list')
if proxy and any(row.split()[-2:]==['tcp:48010','tcp:'+str(proxy['port'])] for row in mapping.splitlines()):
    adb('reverse','--remove','tcp:48010');result['own_adb_reverse_removed']=True
else:result['own_adb_reverse_removed']='already absent or not owned; preserved'
if not direct and (ROOT/'http-proxy-ready.json').exists():
    for target,local in json.loads((ROOT/'http-proxy-ready.json').read_text()).items():
        adb('shell','iptables','-t','nat','-D','OUTPUT','-d',host,'-p','tcp','--dport',target,'-j','DNAT','--to-destination','127.0.0.1:'+target)
        if any(row.split()[-2:]==['tcp:'+target,'tcp:'+str(local)] for row in adb('reverse','--list').splitlines()):adb('reverse','--remove','tcp:'+target)
    result['own_http_routes_removed']=True
adb('emu','kill');result['own_emulator_stop_requested']=avd
result['guest_cleanup']=request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/cleanup.ps1'))
result['guest_shutdown']=request('run',script=str(ROOT.parent/'apollo-microphone/tools/session/shutdown.ps1'))
result['controller_stop']=request('stop')
result['host_protections']=json.loads((ROOT/'host-protections.json').read_text(encoding='utf-8-sig'))
(ROOT/'session-cleanup.json').write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps(result,ensure_ascii=False),flush=True)
