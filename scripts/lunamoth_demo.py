"""Replay what Freefall's brain emits during a couple of short tasks into a
running `lunamoth serve`, through the same tap the brain uses. No model, no
Freefall app, nothing clicked: just the character reacting.

    lunamoth serve --olv-dir ../upstream/Open-LLM-VTuber &
    open http://127.0.0.1:12393
    python scripts/lunamoth_demo.py
"""

from __future__ import annotations

import argparse
import asyncio

from freefall.character_tap import CharacterTap

SCRIPT: list[tuple[float, str, dict]] = [
    (0.0, "task.updated", {"task_id": 1, "state": "active", "title": "打开系统设置的显示器", "origin": "user"}),
    (0.3, "computer.label.updated", {"label": "Working"}),
    (1.5, "computer.commands", {"cmds": [{"verb": "open"}]}),
    (1.0, "say", {"text": "我先打开系统设置。"}),
    (3.0, "computer.commands", {"cmds": [{"verb": "click", "target": {"x": 220, "y": 410}}]}),
    (1.0, "say", {"text": "[joy] 显示器的页面已经开好了，亮度在最上面。"}),
    (4.0, "task.updated", {"task_id": 1, "state": "done", "title": "打开系统设置的显示器", "origin": "user"}),
    (0.2, "computer.label.updated", {"label": "Listening"}),
    (3.0, "task.updated", {"task_id": 2, "state": "active", "title": "找一下上周的发票", "origin": "user"}),
    (1.0, "say", {"text": "在下载文件夹里找到三个 PDF，我挨个看看是哪一张。"}),
    (1.2, "live.activity", {"who": "user", "active": True}),  # you talk over her: she stops at once
    (1.5, "task.updated", {"task_id": 2, "state": "stopped", "title": "找一下上周的发票", "origin": "user"}),
    (3.0, "error", {"code": "demo", "message": "This is only a replay; nothing was clicked."}),
]


async def main(url: str, speed: float) -> None:
    tap = CharacterTap(url)
    if not tap.enabled:
        raise SystemExit(f"{url} is not a loopback ws:// URL")
    for delay, kind, data in SCRIPT:
        await asyncio.sleep(delay / speed)
        print(f"{kind:24} {data}")
        tap.publish(kind, data)
    await asyncio.sleep(4)
    await tap.close()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="ws://127.0.0.1:12393/v1/tap")
    ap.add_argument("--speed", type=float, default=1.0)
    a = ap.parse_args()
    asyncio.run(main(a.url, a.speed))
