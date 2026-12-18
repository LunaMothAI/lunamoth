"""The desktop pet's stage: a tiny protocol for pet/ (the macOS app's web view).

Server -> pet
  {"type": "hello", "name", "model": {url, kScale, ...} | null, "greeting": str | null, "lang": "zh" | "en"}
  {"type": "speak", "id", "text", "audio": base64 WAV | null, "expression": int | null, "seconds"}
  {"type": "emote", "expression": int}
  {"type": "bubble", "text", "role"}          a line shown, not spoken
  {"type": "interrupt"}                       stop talking, close the bubble
Pet -> server
  {"type": "played", "id"}                    the line finished (or was cut)
  {"type": "text", "text"}                    typed into the pet (handed to on_user_text)
  {"type": "state", ...}                      how the pet is doing (Live2D loaded, audio unlocked, size)

The card's first message (first_mes) is the greeting: spoken once, to the
first pet that connects.
"""

from __future__ import annotations

import asyncio
import base64
import logging
import uuid
from typing import Awaitable, Callable

from starlette.websockets import WebSocket, WebSocketDisconnect

from .. import emotion as emo
from ..director import Speak
from ..speech.audio import Clip

log = logging.getLogger("lunamoth.stage.pet")


class PetStage:
    def __init__(
        self,
        model_info: dict | None,
        *,
        name: str = "LunaMoth",
        emotion_map: dict[str, int] | None = None,
        greeting: str | None = None,
        lang: str = "zh",
        playback_grace: float = 2.0,
    ):
        self.model_info = model_info if model_info and model_info.get("url") else None
        self.name = name
        self.emotion_map = {**((model_info or {}).get("emotionMap") or {}), **(emotion_map or {})}
        self.greeting = greeting or None
        self.lang = lang
        self.playback_grace = playback_grace
        self.clients: dict[str, WebSocket] = {}
        self.reports: dict[str, dict] = {}
        self._played: dict[str, asyncio.Event] = {}
        self.on_user_text: Callable[[str], Awaitable[None]] | None = None
        self.on_first_client: Callable[[], Awaitable[None]] | None = None
        self._greeted = False

    async def update(
        self, *, name: str, model_info: dict | None, emotion_map: dict[str, int] | None, greeting: str | None, lang: str
    ) -> None:
        """New settings while running: open pets change name, language and model without reconnecting."""
        self.model_info = model_info if model_info and model_info.get("url") else None
        self.name = name
        self.emotion_map = {**((model_info or {}).get("emotionMap") or {}), **(emotion_map or {})}
        self.greeting = greeting or None
        self.lang = lang
        await self._broadcast({"type": "config", "name": self.name, "model": self.model_info, "lang": self.lang})

    async def serve(self, ws: WebSocket) -> None:
        await ws.accept()
        uid = uuid.uuid4().hex
        self.clients[uid] = ws
        try:
            await ws.send_json(
                {
                    "type": "hello",
                    "name": self.name,
                    "model": self.model_info,
                    "greeting": self.greeting,
                    "lang": self.lang,
                }
            )
            if not self._greeted:
                self._greeted = True
                if self.on_first_client:
                    asyncio.get_running_loop().create_task(self.on_first_client())
            while True:
                msg = await ws.receive_json()
                kind = msg.get("type") if isinstance(msg, dict) else None
                if kind == "played":
                    ev = self._played.get(str(msg.get("id")))
                    if ev:
                        ev.set()
                elif kind == "state":
                    self.reports[uid] = {k: v for k, v in msg.items() if k != "type"}
                elif kind == "text" and self.on_user_text:
                    text = str(msg.get("text", "")).strip()
                    if text:
                        await self.on_user_text(text)
        except (WebSocketDisconnect, RuntimeError, ValueError):
            pass
        finally:
            self.clients.pop(uid, None)
            self.reports.pop(uid, None)

    async def _broadcast(self, msg: dict) -> None:
        for uid, ws in list(self.clients.items()):
            try:
                await ws.send_json(msg)
            except Exception:
                self.clients.pop(uid, None)

    def _expression(self, emotion: str | None) -> int | None:
        return emo.expression_index(emotion, self.emotion_map)

    async def play(self, line: Speak, clip: Clip) -> None:
        if not self.clients:
            return
        lid = uuid.uuid4().hex[:12]
        done = self._played[lid] = asyncio.Event()
        try:
            await self._broadcast(
                {
                    "type": "speak",
                    "id": lid,
                    "text": line.text,
                    "audio": base64.b64encode(clip.wav).decode("ascii") if clip.wav else None,
                    "expression": self._expression(line.emotion),
                    "seconds": round(clip.seconds, 3),
                }
            )
            try:
                await asyncio.wait_for(done.wait(), clip.seconds + self.playback_grace)
            except TimeoutError:
                log.debug("pet did not report %s played", lid)
        finally:
            self._played.pop(lid, None)

    async def emote(self, emotion: str) -> None:
        i = self._expression(emotion)
        if i is not None:
            await self._broadcast({"type": "emote", "expression": i})

    async def subtitle(self, text: str, role: str = "agent") -> None:
        await self._broadcast({"type": "bubble", "text": text, "role": role})

    async def look(self, x: float, y: float) -> None:
        return None

    async def interrupt(self) -> None:
        for ev in self._played.values():
            ev.set()
        await self._broadcast({"type": "interrupt"})


class CompositeStage:
    """Several stages at once (the desktop pet and the browser frontend)."""

    def __init__(self, *stages):
        self.stages = stages

    @property
    def clients(self) -> dict:
        out: dict = {}
        for s in self.stages:
            out.update(getattr(s, "clients", {}) or {})
        return out

    async def play(self, line: Speak, clip: Clip) -> None:
        await asyncio.gather(*(s.play(line, clip) for s in self.stages))

    async def emote(self, emotion: str) -> None:
        await asyncio.gather(*(s.emote(emotion) for s in self.stages))

    async def subtitle(self, text: str, role: str = "agent") -> None:
        await asyncio.gather(*(s.subtitle(text, role) for s in self.stages))

    async def look(self, x: float, y: float) -> None:
        await asyncio.gather(*(s.look(x, y) for s in self.stages))

    async def interrupt(self) -> None:
        await asyncio.gather(*(s.interrupt() for s in self.stages))
