"""The whole chain without a model: a real Freefall Session with the scripted
fake:demo planner -> character tap -> lunamoth (uvicorn) -> a desktop pet socket."""

import asyncio
import json
import socket
import threading
import time

import websockets

from freefall import character_tap
from freefall.config import Config
from freefall.server.session import HEADER, Session
from lunamoth.app import create
from lunamoth.config import Settings
from test_protocol_spec import FakeWS, jpeg


def test_brain_say_reaches_the_desktop_pet(tmp_path, monkeypatch):
    card = tmp_path / "moth.json"
    card.write_text(json.dumps({"spec": "chara_card_v2", "data": {"name": "月蛾"}}, ensure_ascii=False), "utf-8")
    monkeypatch.setenv("LUNAMOTH_CARD", str(card))
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    settings = Settings(port=port, tts="silent", card=card)
    app, character = create(settings)
    import uvicorn

    server = uvicorn.Server(uvicorn.Config(app, host="127.0.0.1", port=port, log_level="warning"))
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    for _ in range(200):
        if server.started:
            break
        time.sleep(0.02)

    async def main():
        tap = character_tap.reset_tap(settings.tap_url)
        heard = []
        async with websockets.connect(f"ws://127.0.0.1:{port}/v1/pet", proxy=None) as pet:
            assert json.loads(await pet.recv())["name"] == "月蛾"
            ws = FakeWS()
            s = Session(Config(provider="fake:demo", decider="local", stt="fake:search"), ws)
            n = 0

            async def says(kind, **data):
                nonlocal n
                n += 1
                await s.receive(json.dumps({"type": kind, "id": f"c{n}", "session": s.id, "ts": 0.1, "data": data}))

            await s.create({"mode": "dry-run", "modes": ["dry-run"], "capabilities": []})
            s.media(HEADER.pack(1, 0.5, 1) + jpeg())
            await says("media.frame.meta", seq=1, width=128, height=96, display=1, scale=2.0, changed_rect=[])
            await says("client.state", held=[], frontmost_app=None, pointer={"x": 1, "y": 1})
            await says("input.text.append", text="打开设置")
            async with asyncio.timeout(20):
                while True:
                    ev = await ws.queue.get()
                    if ev["type"] == "computer.commands":
                        await says(
                            "computer.command.results",
                            results=[
                                dict(cmd_id=c["cmd_id"], ok=True, at=1.0, observed={"via": "dry-run", "planned": []})
                                for c in ev["data"]["cmds"]
                            ],
                        )
                    elif ev["type"] == "ax.query":
                        await says("ax.result", query_id=ev["data"]["query_id"], app=None, elements=[])
                    if ev["type"] == "task.updated" and ev["data"]["state"] == "done":
                        break
                while not heard:
                    msg = json.loads(await pet.recv())
                    if msg["type"] == "speak":
                        heard.append(msg["text"])
                        await pet.send(json.dumps({"type": "played", "id": msg["id"]}))
            await s.close()
        await tap.close()
        return heard

    try:
        heard = asyncio.run(main())
    finally:
        server.should_exit = True
        thread.join(5)
        character_tap.reset_tap(None)
    assert heard == ["This is a dry run. I plan every click and key, and post nothing."]
    assert character.stats.by_type["say"] == 1
    assert character.stats.by_type["task.updated"] == 2
