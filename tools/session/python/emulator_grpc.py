import os,json,time,uuid,sys
from pathlib import Path
import grpc
sys.path.insert(0,str(Path(__file__).parent/'proto'))
import emulator_controller_pb2 as proto
import emulator_controller_pb2_grpc as service

class Emulator:
    def __init__(self):
        directory=Path(os.environ['LOCALAPPDATA'])/'Temp'/'avd'/'running'
        infos=list(directory.glob('pid_*.ini'))
        if not infos: raise RuntimeError('No emulator discovery file')
        latest=max(infos,key=lambda path:path.stat().st_mtime)
        data=dict(line.strip().split('=',1) for line in latest.read_text().splitlines() if '=' in line)
        if data.get('grpc.port')!='8554':raise RuntimeError('Unexpected laboratory gRPC port')
        self.key_path=None
        self.stub=service.EmulatorControllerStub(grpc.insecure_channel('localhost:'+data['grpc.port']))
        if 'grpc.token' in data:
            self.token=data['grpc.token']
        elif 'grpc.jwks' in data:
            import jwt
            from cryptography.hazmat.primitives.asymmetric import ec
            key=ec.generate_private_key(ec.SECP521R1())
            kid='apollo-microphone-lab-'+str(uuid.uuid4())
            public=json.loads(jwt.algorithms.ECAlgorithm.to_jwk(key.public_key()))
            public.update(kid=kid,alg='ES512',use='sig')
            self.key_path=Path(data['grpc.jwks'])/(kid+'.jwk')
            self.key_path.write_text(json.dumps({'keys':[public]}))
            self.token=jwt.encode({'iss':'android-studio','iat':int(time.time()),'exp':int(time.time())+3600},key,algorithm='ES512',headers={'kid':kid,'typ':None})
            time.sleep(1)
        else:self.token=None
    def metadata(self):return [('authorization','Bearer '+self.token)] if self.token else []
    def close(self):
        if self.key_path:self.key_path.unlink(missing_ok=True)
