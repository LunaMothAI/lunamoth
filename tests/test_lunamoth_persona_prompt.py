"""The minimal harness: the card goes first, Freefall's prompt follows unchanged but for the name."""

import json

from freefall import persona
from freefall.brain.prompt import system_prompt
from freefall.live.agent import LIVE_PROMPT

CARD = {
    "spec": "chara_card_v2",
    "data": {
        "name": "月蛾",
        "description": "{{char}} is a quiet digital artist who lives on {{user}}'s desktop.",
        "personality": "quiet, curious",
        "scenario": "",
        "mes_example": "<START>\n{{user}}: hi\n{{char}}: ……嗯。",
        "system_prompt": "",
        "first_mes": "……你来了。",
    },
}


def test_no_card_means_upstream_prompt(monkeypatch):
    monkeypatch.delenv(persona.ENV, raising=False)
    p = system_prompt()
    assert p.startswith("You are Freefall")
    assert persona.apply("You are Freefall, x") == "You are Freefall, x"


def test_card_goes_first(tmp_path, monkeypatch):
    path = tmp_path / "moth.json"
    path.write_text(json.dumps(CARD, ensure_ascii=False), encoding="utf-8")
    monkeypatch.setenv(persona.ENV, str(path))
    p = system_prompt()
    head, _, rest = p.partition("\n\n---\n\n")
    assert head.startswith("# 月蛾")
    assert "月蛾 is a quiet digital artist who lives on the user's desktop." in head
    assert "Personality: quiet, curious" in head
    assert "Scenario" not in head  # empty fields are left out
    assert "the user: hi\n月蛾: ……嗯。" in head
    assert rest.startswith("You are 月蛾, an agent that operates")
    assert 'say "short reply"' in rest  # the rest of Freefall's prompt is untouched
    assert system_prompt(guide=True).startswith("# 月蛾")
    assert (
        persona.apply(LIVE_PROMPT).split("\n\n---\n\n", 1)[1].startswith("You are 月蛾, a voice and screen assistant")
    )


def test_broken_card_is_ignored(tmp_path, monkeypatch):
    path = tmp_path / "bad.json"
    path.write_text("{not json", encoding="utf-8")
    monkeypatch.setenv(persona.ENV, str(path))
    assert system_prompt().startswith("You are Freefall")
    monkeypatch.setenv(persona.ENV, str(tmp_path / "missing.json"))
    assert system_prompt().startswith("You are Freefall")


def test_user_name_for_macros(tmp_path, monkeypatch):
    path = tmp_path / "moth.json"
    path.write_text(json.dumps(CARD, ensure_ascii=False), encoding="utf-8")
    monkeypatch.setenv(persona.ENV, str(path))
    monkeypatch.setenv("LUNAMOTH_USER", "你")
    assert "lives on 你's desktop" in system_prompt()


def test_extra_prompt_follows_the_card(tmp_path, monkeypatch):
    path = tmp_path / "moth.json"
    path.write_text(json.dumps(CARD, ensure_ascii=False), encoding="utf-8")
    monkeypatch.setenv(persona.ENV, str(path))
    monkeypatch.setenv(persona.PROMPT_ENV, "{{char}} 说话不超过两句。")
    p = system_prompt()
    card_at, extra_at, freefall_at = p.index("# 月蛾"), p.index("月蛾 说话不超过两句。"), p.index("You are 月蛾")
    assert card_at < extra_at < freefall_at


def test_extra_prompt_without_a_card(monkeypatch):
    monkeypatch.setenv(persona.PROMPT_ENV, "Be brief.")
    p = system_prompt()
    assert p.startswith("Be brief.\n\n---\n\n") and "You are Freefall" in p
