import asyncio,json,os
from pathlib import Path
async def forward(reader,writer):
    try:
        while block:=await reader.read(65536):
            writer.write(block);await writer.drain()
        if writer.can_write_eof():writer.write_eof();await writer.drain()
    except (ConnectionError,asyncio.CancelledError):pass
async def client(reader,writer):
    remote=None
    try:
        ready=json.loads((Path(__file__).parent.parent/'microphone-vm/session-control/ready.json').read_text(encoding='utf-8-sig'))
        host=ready['host'];host=host.get('value') if isinstance(host,dict) else host
        other,remote=await asyncio.open_connection(host,48010)
        await asyncio.gather(forward(reader,remote),forward(other,writer))
    finally:
        writer.close()
        if remote:remote.close()
async def main():
    server=await asyncio.start_server(client,'127.0.0.1',0)
    value=dict(port=server.sockets[0].getsockname()[1],pid=os.getpid())
    Path('proxy-ready.json').write_text(json.dumps(value))
    print(json.dumps(value),flush=True)
    async with server:await server.serve_forever()
asyncio.run(main())
