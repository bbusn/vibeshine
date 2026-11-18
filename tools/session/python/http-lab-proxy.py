import asyncio,json,os
from lab import ROOT
async def pump(reader,writer):
    try:
        while block:=await reader.read(65536):writer.write(block);await writer.drain()
        if writer.can_write_eof():writer.write_eof();await writer.drain()
    except (ConnectionError,asyncio.CancelledError):pass
async def serve(reader,writer,port):
    remote=None
    try:
        ready=json.loads((ROOT.parent/'microphone-vm/session-control/ready.json').read_text(encoding='utf-8-sig'))['host']
        host=ready.get('value') if isinstance(ready,dict) else ready
        other,remote=await asyncio.open_connection(host,port)
        await asyncio.gather(pump(reader,remote),pump(other,writer))
    finally:
        writer.close()
        if remote:remote.close()
async def main():
    servers={}
    for port in [47984,47989]:servers[port]=await asyncio.start_server(lambda r,w,p=port:serve(r,w,p),'127.0.0.1',0)
    info={str(port):server.sockets[0].getsockname()[1] for port,server in servers.items()}
    (ROOT/'http-proxy-ready.json').write_text(json.dumps(info));print(json.dumps(info),flush=True)
    await asyncio.gather(*(server.serve_forever() for server in servers.values()))
asyncio.run(main())
