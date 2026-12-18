"""The Director: Freefall brain events in, character actions out.

Pure and synchronous on purpose, so every rule has a unit test. The runtime
(lunamoth.runtime) carries the actions out.

Events are what the character tap sends: {"type": ..., "data": {...}} with
the fields listed in freefall.character_tap.ALLOWED.
"""

from __future__ import annotations

import time
from dataclasses import dataclass
from typing import Callable, Union

from . import emotion
from .persona import Persona


@dataclass(frozen=True)
class Speak:
    text: str
    emotion: str = "neutral"
    source: str = "say"  # say | ack | done | stopped | error | api


@dataclass(frozen=True)
class Emote:
    emotion: str


@dataclass(frozen=True)
class Subtitle:
    text: str
    role: str = "agent"  # agent | user | system


@dataclass(frozen=True)
class Interrupt:
    reason: str


@dataclass(frozen=True)
class Look:
    x: float
    y: float


Action = Union[Speak, Emote, Subtitle, Interrupt, Look]

DEDUPE_SECONDS = 3.0


class Director:
    def __init__(self, persona: Persona, *, acks: bool = True, clock: Callable[[], float] = time.monotonic):
        self.persona = persona
        self.acks = acks
        self.clock = clock
        self.live = False  # Freefall Live mode: the realtime model has its own voice
        self.acked: set = set()
        self.finished: set = set()
        self._last_say: tuple[str, float] | None = None

    # -- helpers -------------------------------------------------------------

    def line(self, text: str, source: str = "say") -> Speak | None:
        clean, tags = emotion.split_tags(text)
        if not clean:
            return None
        return Speak(clean, tags[0] if tags else emotion.guess(clean), source)

    def _persona_line(self, kind: str, mood: str) -> Speak | None:
        text = self.persona.line(kind)
        if text is None:
            return None
        clean, tags = emotion.split_tags(text)
        return Speak(clean, tags[0] if tags else mood, kind) if clean else None

    def _duplicate(self, text: str) -> bool:
        now = self.clock()
        last = self._last_say
        self._last_say = (text, now)
        return last is not None and last[0] == text and now - last[1] < DEDUPE_SECONDS

    # -- rules ---------------------------------------------------------------

    def handle(self, event: dict) -> list[Action]:
        kind = event.get("type")
        data = event.get("data") or {}
        handler = getattr(self, "_on_" + str(kind).replace(".", "_"), None)
        return handler(data) if handler else []

    def _on_say(self, d: dict) -> list[Action]:
        text = str(d.get("text", "")).strip()
        if not text or self._duplicate(text):
            return []
        if self.live:
            # The Live model already speaks this; show it, do not voice it twice.
            return [Subtitle(emotion.split_tags(text)[0])]
        s = self.line(text)
        return [s] if s else []

    def _on_task_updated(self, d: dict) -> list[Action]:
        tid, state, origin = d.get("task_id"), d.get("state"), d.get("origin", "user")
        out: list[Action] = []
        if state == "active":
            out.append(Emote("thinking"))
            if self.acks and origin == "user" and tid not in self.acked and not self.live:
                self.acked.add(tid)
                s = self._persona_line("ack", "neutral")
                if s:
                    out.append(s)
        elif state == "done" and tid not in self.finished:
            self.finished.add(tid)
            out.append(Emote("joy"))
            if self.acks and not self.live:
                s = self._persona_line("done", "joy")
                if s:
                    out.append(s)
        elif state == "stopped" and tid not in self.finished:
            self.finished.add(tid)
            out += [Interrupt("task stopped"), Emote("neutral")]
            if self.acks and not self.live:
                s = self._persona_line("stopped", "neutral")
                if s:
                    out.append(s)
        return out

    def _on_computer_label_updated(self, d: dict) -> list[Action]:
        label = d.get("label")
        if label in ("Working", "Thinking"):
            return [Emote("thinking")]
        if label == "Paused":
            return [Emote("neutral")]
        return []

    def _on_computer_commands(self, d: dict) -> list[Action]:
        for c in reversed(d.get("cmds") or []):
            t = c.get("target")
            if isinstance(t, dict):
                return [Look(float(t["x"]), float(t["y"]))]
        return []

    def _on_live_state(self, d: dict) -> list[Action]:
        self.live = bool(d.get("on"))
        return []

    def _on_live_activity(self, d: dict) -> list[Action]:
        # Barge-in: the moment you start talking, the character stops.
        if d.get("who") == "user" and d.get("active"):
            return [Interrupt("user speaking")]
        return []

    def _on_live_transcript(self, d: dict) -> list[Action]:
        if not d.get("final"):
            return []
        text = str(d.get("text", "")).strip()
        return [Subtitle(text, "user" if d.get("role") == "user" else "agent")] if text else []

    def _on_error(self, d: dict) -> list[Action]:
        out: list[Action] = [Emote("sadness")]
        msg = str(d.get("message", "")).strip()
        if msg:
            out.append(Subtitle(msg, "system"))
        if self.acks:
            s = self._persona_line("error", "sadness")
            if s:
                out.append(s)
        return out
