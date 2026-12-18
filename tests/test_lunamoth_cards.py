"""The built-in Quinn cards and what LunaMoth reads from a card."""

import json
from pathlib import Path

from freefall import persona
from freefall.brain.prompt import system_prompt
from lunamoth.app import spoken_greeting, ui_language
from lunamoth.persona.card import WORLD_LIMIT, constant_world, load_card, parse_card

CARDS = Path(__file__).resolve().parents[1] / "cards" / "quinn"


def test_builtin_cards_are_v2_and_load():
    for lang, name, user in (("zh", "小Q", "导师"), ("en", "Quinn", "Mentor")):
        raw = json.loads((CARDS / f"quinn.{lang}.json").read_text(encoding="utf-8"))
        assert raw["spec"] == "chara_card_v2" and raw["spec_version"] == "2.0"
        card = load_card(CARDS / f"quinn.{lang}.json")
        assert (card.name, card.spec, card.user_name) == (name, "v2", user)
        assert card.description and card.system_prompt and card.first_mes
        assert len(card.world) == 2  # only the two always-on entries of ten


def test_openchara_export_without_spec_reads_data():
    card = parse_card({"version": "1.0", "name": "Q", "data": {"name": "Q", "description": "an intern"}})
    assert (card.name, card.description, card.spec) == ("Q", "an intern", "openchara")


def test_world_book_constant_enabled_ordered_and_capped():
    book = {
        "entries": [
            {"constant": True, "enabled": True, "insertion_order": 2, "content": "second"},
            {"constant": False, "enabled": True, "keys": ["x"], "content": "keyword only"},
            {"constant": True, "enabled": False, "content": "disabled"},
            {"constant": True, "insertion_order": 1, "content": "first"},
            {"constant": True, "insertion_order": 3, "content": "x" * WORLD_LIMIT},
        ]
    }
    assert constant_world(book) == ["first", "second"]
    assert constant_world(None) == [] and constant_world({"entries": "no"}) == []


def test_prompt_has_world_and_uses_the_cards_name_for_the_user(monkeypatch):
    monkeypatch.setenv(persona.ENV, str(CARDS / "quinn.zh.json"))
    p = system_prompt()
    assert p.startswith("# 小Q")
    assert "World:\n- " in p and "LunaMoth" in p
    assert "{{user}}" not in p and "导师" in p
    assert p.index("World:") < p.index("You are 小Q")
    # what we leave out: alternate greetings and keyword-triggered lore
    raw = json.loads((CARDS / "quinn.zh.json").read_text(encoding="utf-8"))["data"]
    assert raw["alternate_greetings"][0][:20] not in p
    keyword_entry = next(e for e in raw["character_book"]["entries"] if not e["constant"])
    assert keyword_entry["content"][:20] not in p


def test_spoken_greeting_drops_stage_directions():
    text = "（一片空白的数字空间。）\n\n哇哦。\n\n(A window.)\nHi! I'm Quinn (an intern)."
    assert spoken_greeting(text) == "哇哦。\n\nHi! I'm Quinn (an intern)."


def test_ui_language(monkeypatch):
    monkeypatch.delenv("LUNAMOTH_UI_LANG", raising=False)
    monkeypatch.setenv("LANG", "en_US.UTF-8")
    assert ui_language() == "en"
    monkeypatch.setenv("LUNAMOTH_UI_LANG", "zh")
    assert ui_language() == "zh"
