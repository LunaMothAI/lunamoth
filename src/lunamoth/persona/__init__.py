"""Who the character is: a SillyTavern card plus LunaMoth's own defaults."""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

from .card import Card, CardError, load_card, parse_card

__all__ = ["Card", "CardError", "Persona", "load_card", "parse_card", "load_persona", "DEFAULT_LINES"]

# Quiet, short, first person: LunaMoth 月蛾 is a quiet digital artist.
DEFAULT_LINES: dict[str, list[str]] = {
    "ack": ["嗯，我来。", "好，交给我。", "这就去。"],
    "done": ["好了。", "弄完了。", "完成。"],
    "stopped": ["停下了。"],
    "error": ["唔……这里出了点问题。"],
}


@dataclass
class Persona:
    name: str = "LunaMoth"
    card: Card | None = None
    lines: dict[str, list[str]] = field(default_factory=lambda: {k: list(v) for k, v in DEFAULT_LINES.items()})
    emotion_map: dict[str, int] = field(default_factory=dict)
    voice: str = ""
    _turn: dict[str, int] = field(default_factory=dict)

    @classmethod
    def from_card(cls, card: Card) -> "Persona":
        p = cls(name=card.name, card=card)
        for kind in DEFAULT_LINES:
            got = card.lines(kind)
            if got:
                p.lines[kind] = got
        em = card.lunamoth.get("emotion_map")
        if isinstance(em, dict):
            p.emotion_map = {str(k): int(v) for k, v in em.items() if isinstance(v, int)}
        voice = card.lunamoth.get("voice")
        if isinstance(voice, str):
            p.voice = voice
        return p

    def line(self, kind: str) -> str | None:
        """The next line of a kind, rotating so repeats are spread out (deterministic for tests)."""
        options = self.lines.get(kind) or []
        if not options:
            return None
        i = self._turn.get(kind, 0)
        self._turn[kind] = i + 1
        return options[i % len(options)]


def load_persona(card_path: str | Path | None) -> Persona:
    if card_path is None:
        return Persona()
    return Persona.from_card(load_card(card_path))
