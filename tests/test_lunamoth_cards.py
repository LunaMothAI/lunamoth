"""The built-in 小荧 / Vesper cards and what LunaMoth reads from a card."""

import json
from pathlib import Path

from freefall import persona
from freefall.brain.prompt import system_prompt
from lunamoth.app import spoken_greeting, ui_language
from lunamoth.persona.card import WORLD_LIMIT, constant_world, load_card, parse_card

CARDS = Path(__file__).resolve().parents[1] / "cards" / "vesper"


def test_builtin_cards_are_v2_short_and_load():
    for lang, name, user in (("zh", "小荧", "人类"), ("en", "Vesper", "Human")):
        raw = json.loads((CARDS / f"vesper.{lang}.json").read_text(encoding="utf-8"))
        assert raw["spec"] == "chara_card_v2" and raw["spec_version"] == "2.0"
        card = load_card(CARDS / f"vesper.{lang}.json")
        assert (card.name, card.spec, card.user_name) == (name, "v2", user)
        assert card.description and card.system_prompt and card.first_mes
        assert card.world == [] and not raw["data"]["alternate_greetings"]  # a simple card: no lore
        assert len(card.first_mes) < 100  # spoken aloud on first launch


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


def test_prompt_puts_the_card_first_with_its_name_for_the_user(monkeypatch, tmp_path):
    monkeypatch.setenv(persona.ENV, str(CARDS / "vesper.zh.json"))
    p = system_prompt()
    assert p.startswith("# 小荧")
    assert "{{user}}" not in p and "人类" in p
    assert "You are 小荧" in p and "World:" not in p


def test_world_and_what_we_leave_out(monkeypatch, tmp_path):
    card = {
        "spec": "chara_card_v2",
        "data": {
            "name": "Moth",
            "description": "{{user}}'s helper",
            "first_mes": "Hi.",
            "alternate_greetings": ["ANOTHER GREETING"],
            "extensions": {"chara": {"user_name": "Captain"}},
            "character_book": {
                "entries": [
                    {"constant": True, "enabled": True, "content": "ALWAYS ON LORE"},
                    {"constant": False, "enabled": True, "keys": ["x"], "content": "KEYWORD LORE"},
                ]
            },
        },
    }
    f = tmp_path / "moth.json"
    f.write_text(json.dumps(card))
    monkeypatch.setenv(persona.ENV, str(f))
    p = system_prompt()
    assert "World:\n- ALWAYS ON LORE" in p and "Captain's helper" in p
    assert p.index("World:") < p.index("You are Moth")
    assert "ANOTHER GREETING" not in p and "KEYWORD LORE" not in p


def test_spoken_greeting_drops_stage_directions():
    text = "（一片空白的数字空间。）\n\n哇哦。\n\n(A window.)\nHi! I'm Vesper (a moth)."
    assert spoken_greeting(text) == "哇哦。\n\nHi! I'm Vesper (a moth)."


def test_ui_language(monkeypatch):
    monkeypatch.delenv("LUNAMOTH_UI_LANG", raising=False)
    monkeypatch.setenv("LANG", "en_US.UTF-8")
    assert ui_language() == "en"
    monkeypatch.setenv("LUNAMOTH_UI_LANG", "zh")
    assert ui_language() == "zh"
