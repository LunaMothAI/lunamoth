"""The real Freefall brain, no model and no app: a dry-run session with the
scripted `fake:demo` planner, driven by a stand-in client, with the character
tap on. Whatever the brain says shows up on a running `lunamoth serve` (and
on the desktop pet, if it is open).

    lunamoth serve --olv-dir ../upstream/Open-LLM-VTuber &
    LUNAMOTH_CARD=path/to/card.json python scripts/lunamoth_brain_smoke.py "打开系统设置"

Prints every event the brain emits, and the first lines of the planner's
system prompt so you can see the card in front of it.
"""

from __future__ import annotations

import asyncio
import json
import os
import sys
from io import BytesIO

from PIL import Image

from freefall import character_tap
from freefall.brain import loop as brain_loop
from freefall.config import Config
from freefall.server.session import HEADER, Session

TAP = os.environ.setdefault(character_tap.ENV, "ws://127.0.0.1:12393/v1/tap")


class StandInClient:
    def __init__(self):
        self.queue: asyncio.Queue = asyncio.Queue()

    async def send(self, msg):
        if isinstance(msg, str):
            await self.queue.put(json.loads(msg))


def jpeg(w=1280, h=800) -> bytes:
    buf = BytesIO()
    Image.new("RGB", (w, h), "white").save(buf, "JPEG")
    return buf.getvalue()


async def main(text: str) -> None:
    prompts: list[str] = []
    real = brain_loop.system_prompt

    def spy(*a, **kw):
        p = real(*a, **kw)
        prompts.append(p)
        return p

    brain_loop.system_prompt = spy
    character_tap.reset_tap(TAP)

    ws = StandInClient()
    s = Session(Config(provider="fake:demo", decider="local", stt="fake:search"), ws)
    n = 0

    async def say(kind, **data):
        nonlocal n
        n += 1
        await s.receive(json.dumps({"type": kind, "id": f"evt_c{n}", "session": s.id, "ts": 0.1, "data": data}))

    await s.create({"client": "lunamoth-smoke/0", "mode": "dry-run", "modes": ["dry-run"], "capabilities": []})
    s.media(HEADER.pack(1, 0.5, 1) + jpeg())
    await say("media.frame.meta", seq=1, width=1280, height=800, display=1, scale=2.0, changed_rect=[])
    await say("client.state", held=[], frontmost_app=None, pointer={"x": 10, "y": 10})
    await say("input.text.append", text=text)
    async with asyncio.timeout(30):
        while True:
            ev = await ws.queue.get()
            d = ev["data"]
            print(f"{ev['type']:26} {json.dumps(d, ensure_ascii=False)[:110]}")
            if ev["type"] == "computer.commands":
                results = [
                    dict(cmd_id=c["cmd_id"], ok=True, at=1.0, observed={"via": "dry-run", "planned": []})
                    for c in d["cmds"]
                ]
                await say("computer.command.results", results=results)
            elif ev["type"] == "ax.query":
                await say("ax.result", query_id=d["query_id"], app=None, elements=[])
            elif ev["type"] == "confirm.request":
                await say("confirm.reply", confirm_id=d["confirm_id"], approved=False)
            if ev["type"] == "task.updated" and d["state"] in ("done", "stopped"):
                break
    await asyncio.sleep(1.5)  # let the tap deliver the last events
    await s.close()
    await character_tap.get_tap().close()
    if prompts:
        print("\n--- planner system prompt (first 12 lines) ---")
        print("\n".join(prompts[0].splitlines()[:12]))


if __name__ == "__main__":
    asyncio.run(main(" ".join(sys.argv[1:]) or "打开系统设置"))
