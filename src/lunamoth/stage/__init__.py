"""Stages show the character. A stage gets lines with their audio, emotions,
subtitles and interruptions; how it renders them is its own business."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Protocol

from ..director import Speak
from ..speech.audio import Clip


class Stage(Protocol):
    async def play(self, line: Speak, clip: Clip) -> None: ...
    async def emote(self, emotion: str) -> None: ...
    async def subtitle(self, text: str, role: str = "agent") -> None: ...
    async def look(self, x: float, y: float) -> None: ...
    async def interrupt(self) -> None: ...


@dataclass
class RecordingStage:
    """Keeps what it was asked to do. Headless runs and tests."""

    events: list[tuple] = field(default_factory=list)
    play_seconds: float | None = 0.0  # None: as long as the clip

    async def play(self, line: Speak, clip: Clip) -> None:
        import asyncio

        self.events.append(("play", line.text, line.emotion))
        await asyncio.sleep(clip.seconds if self.play_seconds is None else self.play_seconds)

    async def emote(self, emotion: str) -> None:
        self.events.append(("emote", emotion))

    async def subtitle(self, text: str, role: str = "agent") -> None:
        self.events.append(("subtitle", role, text))

    async def look(self, x: float, y: float) -> None:
        self.events.append(("look", x, y))

    async def interrupt(self) -> None:
        self.events.append(("interrupt",))
