"""Run from app with a Python environment containing websockets."""

import asyncio
import json

from websockets.asyncio.server import serve


async def main():
    connections, unexpected, first = [], [], []

    async def peer(ws):
        connections.append(True)
        n = len(connections)
        await ws.recv()
        await ws.send(json.dumps(dict(type="session.created", id=str(n), ts=0, data=dict(session=f"local{n}"))))
        if n == 1:
            async with asyncio.timeout(3):
                async for event in ws:
                    if isinstance(event, str) and json.loads(event)["type"] == "input.text.append":
                        first.append(True)
                        break
            await asyncio.sleep(0.35)
            ws.transport.abort()
            return
        await asyncio.sleep(0.25)
        safety = dict(
            type="computer.safety.finished",
            id="guard",
            ts=1,
            data=dict(cmd_id="lab", outcome="block", reason="manual:payment"),
        )
        await ws.send(json.dumps(safety))
        async for event in ws:
            if isinstance(event, str) and json.loads(event)["type"].startswith(
                ("input.text", "input.audio", "confirm.")
            ):
                unexpected.append(True)

    async with serve(peer, "127.0.0.1", 0) as server:
        port = server.sockets[0].getsockname()[1]
        proc = await asyncio.create_subprocess_exec(
            "env", f"STARGLINT_LOOPBACK_PORT={port}", "swift", "test", "--filter", "loopbackDropReconnectAndHandoff"
        )
        status = await proc.wait()
        assert status == 0 and len(connections) == 2 and first == [True] and not unexpected, (
            status,
            len(connections),
            len(unexpected),
        )


if __name__ == "__main__":
    asyncio.run(main())
