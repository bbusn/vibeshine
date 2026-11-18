import requests,xml.etree.ElementTree as ET,zipfile,hashlib,json,shutil
from pathlib import Path
root=Path(__file__).parent
base='https://dl.google.com/android/repository/sys-img/android/'
r=requests.get(base+'sys-img2-1.xml',timeout=30);r.raise_for_status();xml=ET.fromstring(r.content)
for package in xml.iter():
    if package.tag.endswith('remotePackage') and package.attrib.get('path')=='system-images;android-30;default;x86_64':break
else:raise RuntimeError('Official API 30 default x86_64 image not found')
values={e.tag.rsplit('}',1)[-1]:e.text for e in package.iter() if e.text and e.text.strip()}
url=values['url'];checksum=values['checksum'];archive=root/'android30-system-image.zip'
print(json.dumps(dict(url=base+url,bytes=values['size'],checksum=checksum)),flush=True)
if not archive.exists():
    with requests.get(base+url,stream=True,timeout=120) as response:
        response.raise_for_status()
        with archive.with_suffix('.tmp').open('wb') as out:
            for chunk in response.iter_content(1024*1024):out.write(chunk)
    archive.with_suffix('.tmp').rename(archive)
assert hashlib.sha1(archive.read_bytes()).hexdigest()==checksum
sdk=root/'sdk-api30';destination=sdk/'system-images/android-30/default';destination.mkdir(parents=True,exist_ok=True)
with zipfile.ZipFile(archive) as z:z.extractall(destination)
tools=sdk/'platform-tools';tools.mkdir(exist_ok=True)
global_sdk=Path.home()/'AppData/Local/Android/Sdk'
for filename in ['adb.exe','AdbWinApi.dll','AdbWinUsbApi.dll']:shutil.copyfile(global_sdk/'platform-tools'/filename,tools/filename)
avds=root/'avd-api30';avd=avds/'ApolloMicrophone_API30.avd';avd.mkdir(parents=True,exist_ok=True)
(avds/'ApolloMicrophone_API30.ini').write_text('avd.ini.encoding=UTF-8\npath='+str(avd)+'\ntarget=android-30\n')
config={
 'AvdId':'ApolloMicrophone_API30','avd.ini.displayname':'Apollo Microphone API 30 Lab',
 'abi.type':'x86_64','tag.id':'default','tag.display':'Default','image.sysdir.1':str(destination/'x86_64')+'\\',
 'hw.cpu.arch':'x86_64','hw.cpu.ncore':'4','hw.ramSize':'2048','disk.dataPartition.size':'2G',
 'hw.lcd.width':'720','hw.lcd.height':'1280','hw.lcd.density':'320','hw.gpu.enabled':'yes','hw.gpu.mode':'host',
 'hw.audioInput':'yes','hw.audioOutput':'yes','hw.keyboard':'yes','hw.mainKeys':'no','hw.sensors.orientation':'yes',
 'showDeviceFrame':'no','fastboot.forceColdBoot':'yes','fastboot.forceFastBoot':'no','PlayStore.enabled':'false'
}
(avd/'config.ini').write_text('\n'.join(k+'='+v for k,v in config.items())+'\n')
(root/'api30-image-source.json').write_text(json.dumps(dict(url=base+url,sha1=checksum,config=config),indent=2))
print('Isolated API 30 system image and AVD ready',flush=True)
