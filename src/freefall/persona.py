"""The character's card at the front of the prompt. That is the whole harness.

When LUNAMOTH_CARD names a SillyTavern card (.json or .png), the planner and
the Live model get the card first, then Freefall's own prompt unchanged except
that "You are Freefall" becomes the character's name. No other instructions.
Unset: the prompts are exactly upstream's.
"""

from __future__ import annotations

import logging
import os
from functools import lru_cache
from pathlib import Path

log = logging.getLogger("freefall.persona")

ENV = "LUNAMOTH_CARD"


def _macros(text: str, name: str, card_user: str = "") -> str:
    user = os.environ.get("LUNAMOTH_USER", "").strip() or card_user or "the user"
    for a, b in (("{{char}}", name), ("{{user}}", user), ("<BOT>", name), ("<USER>", user)):
        text = text.replace(a, b).replace(a.lower(), b)
    return text.strip()


def render(card) -> str:
    """The card as plain text: who they are, then their world, then how they talk."""
    name = card.name
    user = getattr(card, "user_name", "")
    world = "\n".join(f"- {w}" for w in getattr(card, "world", []) or [])
    parts = [f"# {name}"]
    if card.system_prompt:
        parts.append(_macros(card.system_prompt, name, user))
    for label, value in (
        ("", card.description),
        ("Personality", card.personality),
        ("Scenario", card.scenario),
        ("World", world),
        ("Example dialogue", card.mes_example),
    ):
        if value.strip():
            text = _macros(value, name, user)
            parts.append(f"{label}:\n{text}" if label == "World" else f"{label}: {text}" if label else text)
    if card.post_history_instructions:
        parts.append(_macros(card.post_history_instructions, name, user))
    return "\n\n".join(parts)


@lru_cache(maxsize=4)
def _load(path: str, mtime: float):
    from lunamoth.persona.card import load_card

    return load_card(path)


def current_card():
    path = os.environ.get(ENV, "").strip()
    if not path:
        return None
    p = Path(path).expanduser()
    try:
        return _load(str(p), p.stat().st_mtime)
    except Exception as e:  # a broken card must not stop the brain
        log.warning("character card %s not used: %s", p, e)
        return None


PROMPT_ENV = "LUNAMOTH_PROMPT"


def extra() -> str:
    """Free text the user wrote in the pet's settings: it follows the card."""
    return os.environ.get(PROMPT_ENV, "").strip()


def apply(prompt: str, card=None) -> str:
    """Card first (then any extra persona text), then Freefall's prompt with the character's name."""
    card = card if card is not None else current_card()
    more = extra()
    if card is None:
        return f"{more}\n\n---\n\n{prompt}" if more else prompt
    head = render(card) + (f"\n\n{_macros(more, card.name, getattr(card, 'user_name', ''))}" if more else "")
    return head + "\n\n---\n\n" + prompt.replace("You are Freefall", f"You are {card.name}", 1)
