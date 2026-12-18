"""Character tap: a copy of selected brain events for the LunaMoth character.

Off unless FREEFALL_CHARACTER_TAP names a loopback WebSocket URL, for example
ws://127.0.0.1:12393/v1/tap. When on, every event the brain emits to the app
also goes through `publish`, which keeps only the events in ALLOWED, strips
them to the fields in ALLOWED, and queues them for a background sender.

Rules:
- Never blocks and never raises into the brain: a full queue drops the oldest
  event; a closed or missing character process just means nothing is sent.
- Never replays a backlog: an event still queued after STALE_SECONDS is dropped.
- Loopback only, like the brain itself: any other host is refused at start.
- Command lines are reduced to their verb and target point. Typed text,
  element tables, frames, accessibility trees and keys never leave the brain.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import time
from urllib.parse import urlparse

log = logging.getLogger("freefall.character_tap")

ENV = "FREEFALL_CHARACTER_TAP"
QUEUE_MAX = 256
# A line is only worth saying while it is current: events older than this are
# dropped instead of sent, so a character that starts late does not replay a backlog.
STALE_SECONDS = 5.0
_now = time.monotonic  # tests replace this, never time.monotonic itself (asyncio uses it)
LOOPBACK = {"127.0.0.1", "::1", "localhost"}

# event type -> fields kept from its data
ALLOWED: dict[str, tuple[str, ...]] = {
    "say": ("text",),
    "task.updated": ("task_id", "state", "title", "origin"),
    "computer.label.updated": ("label",),
    "live.state": ("on", "provider"),
    "live.transcript": ("role", "text", "final"),
    "live.activity": ("who", "active", "interrupted"),
    "error": ("code", "message"),
}


def _verb(line: str) -> str:
    return line.strip().split(" ", 1)[0].lower() if line else ""


def sanitize(kind: str, data: dict) -> dict | None:
    """The part of one brain event the character may see, or None."""
    if kind == "computer.commands":
        cmds = []
        for c in data.get("cmds") or []:
            item = {"verb": _verb(str(c.get("line", "")))}
            target = c.get("target")
            if isinstance(target, dict) and "x" in target and "y" in target:
                item["target"] = {"x": target["x"], "y": target["y"]}
            cmds.append(item)
        return {"cmds": cmds}
    fields = ALLOWED.get(kind)
    if fields is None:
        return None
    return {k: data[k] for k in fields if k in data}


def loopback_url(url: str) -> bool:
    try:
        p = urlparse(url)
    except ValueError:
        return False
    return p.scheme in ("ws", "wss") and (p.hostname or "") in LOOPBACK


class CharacterTap:
    def __init__(self, url: str | None):
        self.url = url if url and loopback_url(url) else None
        if url and not self.url:
            log.warning("character tap refused: %s is not a loopback ws:// URL", url)
        self.queue: asyncio.Queue[tuple[float, str]] | None = None
        self.task: asyncio.Task | None = None
        self.dropped = 0

    @property
    def enabled(self) -> bool:
        return self.url is not None

    def publish(self, kind: str, data: dict) -> None:
        if not self.enabled:
            return
        try:
            clean = sanitize(kind, data)
            if clean is None:
                return
            self._ensure_started()
            frame = json.dumps({"type": kind, "ts": time.time(), "data": clean}, ensure_ascii=False)
            assert self.queue is not None
            if self.queue.full():
                self.queue.get_nowait()
                self.dropped += 1
            self.queue.put_nowait((_now(), frame))
        except Exception:  # the brain must never fail because of the tap
            log.debug("character tap publish failed", exc_info=True)

    def _ensure_started(self) -> None:
        if self.task is None or self.task.done():
            if self.queue is None:
                self.queue = asyncio.Queue(QUEUE_MAX)
            self.task = asyncio.get_running_loop().create_task(self._run(), name="character-tap")

    async def _run(self) -> None:
        import websockets

        assert self.queue is not None and self.url is not None
        delay = 0.5
        while True:
            try:
                async with websockets.connect(self.url, open_timeout=2, proxy=None) as ws:
                    delay = 0.5
                    while True:
                        queued_at, frame = await self.queue.get()
                        if _now() - queued_at > STALE_SECONDS:
                            self.dropped += 1
                            continue
                        await ws.send(frame)
            except asyncio.CancelledError:
                raise
            except Exception:
                await asyncio.sleep(delay)
                delay = min(delay * 2, 10.0)

    async def close(self) -> None:
        if self.task is not None:
            self.task.cancel()
            try:
                await self.task
            except BaseException:
                pass
            self.task = None


_TAP: CharacterTap | None = None


def get_tap() -> CharacterTap:
    global _TAP
    if _TAP is None:
        _TAP = CharacterTap(os.environ.get(ENV))
    return _TAP


def reset_tap(url: str | None = None) -> CharacterTap:
    """Tests: replace the process-wide tap."""
    global _TAP
    _TAP = CharacterTap(url)
    return _TAP
