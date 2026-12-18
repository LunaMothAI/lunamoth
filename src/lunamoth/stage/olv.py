"""Open-LLM-VTuber's Live2D web frontend as LunaMoth's stage.

The frontend expects to talk to Open-LLM-VTuber's own backend over
/client-ws. This module speaks the part of that protocol the frontend needs
to show a character, so the prebuilt frontend runs unchanged and Open-LLM-
VTuber's backend (its ASR, LLM and TTS) is not needed at all:

  connect  -> full-text, set-model-and-conf (the Live2D model)
  one line -> control conversation-chain-start, audio {audio, volumes,
              display_text, actions.expressions}, backend-synth-complete,
              (frontend) frontend-playback-complete, force-new-message,
              control conversation-chain-end
  stop     -> interrupt-signal

The microphone stays with Freefall: start-mic is never sent and audio the
frontend sends anyway is ignored. Text typed into the frontend is handed to
`on_user_text` (the runtime forwards it to Freefall later; see ROADMAP).
"""

from __future__ import annotations

import asyncio
import base64
import json
import logging
import uuid
from pathlib import Path
from typing import Awaitable, Callable

from starlette.websockets import WebSocket, WebSocketDisconnect

from .. import emotion as emo
from ..director import Speak
from ..speech.audio import SLICE_MS, Clip, volumes

log = logging.getLogger("lunamoth.stage.olv")

FALLBACK_MODEL = {
    "name": "none",
    "url": "",
    "kScale": 0.5,
    "initialXshift": 0,
    "initialYshift": 0,
    "emotionMap": {},
}


def load_model_info(olv_dir: Path | None, name: str) -> dict:
    """The model's entry in Open-LLM-VTuber's model_dict.json."""
    if olv_dir is None:
        return dict(FALLBACK_MODEL)
    path = olv_dir / "model_dict.json"
    try:
        models = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        log.warning("cannot read %s", path)
        return dict(FALLBACK_MODEL)
    for m in models:
        if m.get("name") == name:
            return m
    log.warning("no Live2D model named %r in %s; using %r", name, path, models[0].get("name") if models else None)
    return models[0] if models else dict(FALLBACK_MODEL)


class OLVStage:
    def __init__(
        self,
        model_info: dict,
        *,
        name: str = "LunaMoth",
        avatar: str | None = None,
        emotion_map: dict[str, int] | None = None,
        playback_grace: float = 2.0,
    ):
        self.model_info = model_info
        self.name = name
        self.avatar = avatar
        # The card's emotion_map wins over the model's own.
        self.emotion_map = {**(model_info.get("emotionMap") or {}), **(emotion_map or {})}
        self.playback_grace = playback_grace
        self.clients: dict[str, WebSocket] = {}
        self._played = asyncio.Event()
        self.on_user_text: Callable[[str], Awaitable[None]] | None = None

    # -- the frontend's socket -------------------------------------------------

    async def serve(self, ws: WebSocket) -> None:
        await ws.accept()
        uid = uuid.uuid4().hex
        self.clients[uid] = ws
        try:
            await ws.send_json({"type": "full-text", "text": "Connection established"})
            await ws.send_json(
                {
                    "type": "set-model-and-conf",
                    "model_info": self.model_info,
                    "conf_name": self.name,
                    "conf_uid": "lunamoth",
                    "client_uid": uid,
                }
            )
            while True:
                await self._from_frontend(ws, await ws.receive_json())
        except (WebSocketDisconnect, RuntimeError):
            pass
        finally:
            self.clients.pop(uid, None)

    async def _from_frontend(self, ws: WebSocket, msg: dict) -> None:
        kind = msg.get("type")
        if kind == "frontend-playback-complete":
            self._played.set()
        elif kind == "heartbeat":
            await ws.send_json({"type": "heartbeat-ack"})
        elif kind == "fetch-history-list":
            await ws.send_json({"type": "history-list", "histories": []})
        elif kind == "fetch-configs":
            await ws.send_json({"type": "config-files", "configs": []})
        elif kind == "fetch-backgrounds":
            await ws.send_json({"type": "background-files", "files": []})
        elif kind == "text-input" and self.on_user_text:
            text = str(msg.get("text", "")).strip()
            if text:
                await self.on_user_text(text)
        # mic-audio-data, mic-audio-end, interrupt-signal from the frontend: the
        # microphone and turn-taking belong to Freefall, so these are ignored.

    async def _broadcast(self, msg: dict) -> None:
        dead = []
        for uid, ws in list(self.clients.items()):
            try:
                await ws.send_json(msg)
            except Exception:
                dead.append(uid)
        for uid in dead:
            self.clients.pop(uid, None)

    # -- Stage -------------------------------------------------------------------

    def _expressions(self, emotion: str | None) -> list[int]:
        i = emo.expression_index(emotion, self.emotion_map)
        return [i] if i is not None else []

    def audio_payload(self, line: Speak, clip: Clip | None) -> dict:
        return {
            "type": "audio",
            "audio": base64.b64encode(clip.wav).decode("ascii") if clip else None,
            "volumes": volumes(clip.wav) if clip else [],
            "slice_length": SLICE_MS,
            "display_text": {"text": line.text, "name": self.name, "avatar": self.avatar},
            "actions": {"expressions": self._expressions(line.emotion)},
            "forwarded": False,
        }

    async def play(self, line: Speak, clip: Clip) -> None:
        if not self.clients:
            return
        self._played.clear()
        await self._broadcast({"type": "control", "text": "conversation-chain-start"})
        await self._broadcast(self.audio_payload(line, clip))
        await self._broadcast({"type": "backend-synth-complete"})
        try:
            await asyncio.wait_for(self._played.wait(), clip.seconds + self.playback_grace)
        except TimeoutError:
            log.debug("no frontend-playback-complete for %r", line.text[:40])
        finally:
            await self._end_turn()

    async def _end_turn(self) -> None:
        await self._broadcast({"type": "force-new-message"})
        await self._broadcast({"type": "control", "text": "conversation-chain-end"})

    async def emote(self, emotion: str) -> None:
        exprs = self._expressions(emotion)
        if exprs and self.clients:
            await self._broadcast(
                {
                    "type": "audio",
                    "audio": None,
                    "volumes": [],
                    "slice_length": SLICE_MS,
                    "display_text": None,
                    "actions": {"expressions": exprs},
                    "forwarded": False,
                }
            )

    async def subtitle(self, text: str, role: str = "agent") -> None:
        await self._broadcast({"type": "full-text", "text": text})

    async def look(self, x: float, y: float) -> None:
        # The OLV frontend has no gaze message; a LunaMoth frontend will (ROADMAP).
        return None

    async def interrupt(self) -> None:
        self._played.set()
        await self._broadcast({"type": "interrupt-signal"})
