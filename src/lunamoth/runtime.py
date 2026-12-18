"""Wires the Director, the Speaker and a Stage into one running character."""

from __future__ import annotations

import logging
from dataclasses import dataclass, field

from .config import Settings
from .director import Action, Director, Emote, Interrupt, Look, Speak, Subtitle
from .persona import Persona, load_persona
from .speech.speaker import Speaker
from .speech.tts import TTS, make_tts

log = logging.getLogger("lunamoth")


@dataclass
class Stats:
    events: int = 0
    lines: int = 0
    interrupts: int = 0
    by_type: dict[str, int] = field(default_factory=dict)


class Character:
    def __init__(self, persona: Persona, tts: TTS, stage, *, acks: bool = True):
        self.persona = persona
        self.stage = stage
        self.director = Director(persona, acks=acks)
        self.speaker = Speaker(tts, stage)
        self.stats = Stats()

    def use(self, persona: Persona | None = None, tts: TTS | None = None) -> None:
        """A new card or voice while running; the next line uses it."""
        if persona is not None:
            self.persona = persona
            self.director.persona = persona
        if tts is not None:
            self.speaker.tts = tts

    @classmethod
    def from_settings(cls, settings: Settings, stage) -> "Character":
        persona = load_persona(settings.card)
        return cls(persona, make_tts(settings, persona.voice), stage, acks=settings.acks)

    async def feed(self, event: dict) -> list[Action]:
        """One brain event from the tap."""
        self.stats.events += 1
        kind = str(event.get("type"))
        self.stats.by_type[kind] = self.stats.by_type.get(kind, 0) + 1
        actions = self.director.handle(event)
        await self.act(actions)
        return actions

    async def act(self, actions: list[Action]) -> None:
        for a in actions:
            if isinstance(a, Speak):
                if self.speaker.say(a):
                    self.stats.lines += 1
            elif isinstance(a, Emote):
                await self.stage.emote(a.emotion)
            elif isinstance(a, Subtitle):
                await self.stage.subtitle(a.text, a.role)
            elif isinstance(a, Interrupt):
                self.stats.interrupts += 1
                await self.speaker.interrupt(a.reason)
            elif isinstance(a, Look):
                await self.stage.look(a.x, a.y)

    async def say(self, text: str, emotion: str | None = None, interrupt: bool = False) -> Speak | None:
        """A line from outside the brain: the control API or an MCP client."""
        line = self.director.line(text, source="api")
        if line is None:
            return None
        if emotion:
            line = Speak(line.text, emotion, "api")
        if interrupt:
            await self.speaker.interrupt("api")
        self.speaker.say(line)
        self.stats.lines += 1
        return line

    def status(self) -> dict:
        return {
            "name": self.persona.name,
            "card": self.persona.card.spec if self.persona.card else None,
            "tts": getattr(self.speaker.tts, "name", "?"),
            "live": self.director.live,
            "speaking": self.speaker.current.text if self.speaker.current else None,
            "queued": self.speaker.queue.qsize(),
            "stage_clients": len(getattr(self.stage, "clients", {}) or {}),
            "pets": [
                r
                for st in getattr(self.stage, "stages", (self.stage,))
                for r in (getattr(st, "reports", {}) or {}).values()
            ],
            "events": self.stats.events,
            "lines": self.stats.lines,
            "interrupts": self.stats.interrupts,
            "by_type": dict(self.stats.by_type),
        }
