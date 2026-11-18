import struct,json
from pathlib import Path
import numpy as np,soundfile as sf
root=Path(__file__).resolve().parent
b=(root/'microphone-pcm.pcapng').read_bytes();offset=0;res=[];groups={};invalid=0
while offset+12<=len(b):
    kind,size=struct.unpack_from('<II',b,offset)
    if size<12:raise RuntimeError('Invalid pcapng block')
    if kind==1:
        resolution=1e-6;p=offset+16
        while p+4<=offset+size-4:
            code,length=struct.unpack_from('<HH',b,p);p+=4
            if not code:break
            if code==9 and length:
                n=b[p];resolution=(2.0 if n&128 else 10.0)**-(n&127)
            p+=(length+3)//4*4
        res.append(resolution)
    if kind==6:
        interface,hi,lo,caplen,_=struct.unpack_from('<IIIII',b,offset+8)
        packet=b[offset+28:offset+28+caplen]
        if len(packet)>=42 and packet[12:14]==b'\x08\x00' and packet[23]==17:
            ip=14;udp=ip+(packet[ip]&15)*4
            sport,dport,length,_=struct.unpack_from('!HHHH',packet,udp)
            raw=packet[udp+8:udp+length]
            if dport==48000 and raw[:6]==b'AMIC\x01\x02':
                if len(raw)!=1000:invalid+=1
                else:
                    epoch,seq=struct.unpack_from('!II',raw,24)
                    key=(raw[8:24],epoch)
                    group=groups.setdefault(key,{})
                    if seq not in group:group[seq]=dict(time=((hi<<32)|lo)*res[interface],pcm=raw[40:])
    offset+=size
key,group=max(groups.items(),key=lambda pair:len(pair[1]))
seqs=sorted(group);times=np.array([group[q]['time'] for q in seqs]);delta=np.diff(times)
missing=(seqs[-1]-seqs[0]+1)-len(seqs)
pcm=b''.join(group[q]['pcm'] if q in group else bytes(960) for q in range(seqs[0],seqs[-1]+1))
sf.write(root/'speech-wire.wav',np.frombuffer(pcm,dtype='<i2'),48000,subtype='PCM_16')
report=dict(packets=len(seqs),first_sequence=seqs[0],last_sequence=seqs[-1],missing_packets=missing,invalid_packets=invalid,
    expected_duration_seconds=(seqs[-1]-seqs[0])/100,arrival_duration_seconds=float(times[-1]-times[0]),
    interarrival_ms_median=float(np.median(delta)*1000),interarrival_ms_p99=float(np.quantile(delta,.99)*1000),
    maximum_gap_ms=float(np.max(delta)*1000),gaps_above_20ms=int(np.count_nonzero(delta>.020)),gaps_above_150ms=int(np.count_nonzero(delta>.150)))
(root/'pcm-packet-timing.json').write_text(json.dumps(report,indent=2))
print(json.dumps(report))
