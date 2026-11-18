"""Generate laboratory client stubs from the pinned AOSP emulator protocol."""
from pathlib import Path
import grpc_tools,grpc_tools.protoc
root=Path(__file__).parent/'proto';root.mkdir(exist_ok=True)
status=grpc_tools.protoc.main(['protoc','-I'+str(root),'-I'+str(Path(grpc_tools.__file__).parent/'_proto'),'--python_out='+str(root),'--grpc_python_out='+str(root),str(root/'emulator_controller.proto')])
if status:raise SystemExit(status)
print('Emulator gRPC laboratory client generated')
