import time,sys,json,grpc
import numpy as np
import soundfile as sf
from google.protobuf.empty_pb2 import Empty
from emulator_grpc import Emulator,proto
from android import adb

def inject(path,lead=2,tail=2,realtime=False,enable_gate=True):
    signal,rate=sf.read(path,dtype='int16',always_2d=True)
    assert rate==48000 and signal.shape[1]==1
    pcm=np.concatenate([np.zeros((int(rate*lead),1),np.int16),signal,np.zeros((int(rate*tail),1),np.int16)])
    e=Emulator()
    previous=None
    try:previous=e.stub.getMicrophoneState(Empty(),metadata=e.metadata(),timeout=5)
    except grpc.RpcError as error:
        if error.code()!=grpc.StatusCode.UNIMPLEMENTED:raise
    try:
        if previous is not None:e.stub.setMicrophoneState(proto.MicrophoneState(realAudioEnabled=False),metadata=e.metadata(),timeout=5)
        start=time.monotonic()
        def packets():
            for offset in range(0,len(pcm),480):
                # Pace packets and let emulator backpressure absorb scheduling jitter.
                delay=start+offset/rate-time.monotonic()
                if delay>0:time.sleep(delay)
                packet=proto.AudioPacket(timestamp=time.time_ns()//1000,audio=pcm[offset:offset+480].tobytes())
                if offset==0:packet.format.CopyFrom(proto.AudioFormat(samplingRate=rate,channels=proto.AudioFormat.Mono,format=proto.AudioFormat.AUD_FMT_S16,mode=proto.AudioFormat.MODE_REAL_TIME if realtime else proto.AudioFormat.MODE_UNSPECIFIED))
                yield packet
        # Register the file-backed input before enabling the emulator audio gate.
        # HDA does not consume injected frames while that gate is disabled.
        call=e.stub.injectAudio.future(packets(),metadata=e.metadata(),timeout=len(pcm)/rate+15)
        time.sleep(.2)
        if enable_gate:adb('emu','avd','hostmicon')
        call.result()
        print(json.dumps({'injected_seconds':len(pcm)/rate,'elapsed_seconds':time.monotonic()-start}),flush=True)
    finally:
        adb('emu','avd','hostmicoff')
        try:
            if previous is not None:e.stub.setMicrophoneState(previous,metadata=e.metadata(),timeout=5)
        finally:e.close()
if __name__=='__main__':inject(sys.argv[1] if len(sys.argv)>1 else 'speech-inject-48k.wav')
