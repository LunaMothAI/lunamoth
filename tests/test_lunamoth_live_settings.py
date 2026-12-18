"""Settings that apply while running: the brain's persona file, /v1/config, the macOS voice."""

import json
from pathlib import Path

from starlette.testclient import TestClient

from freefall import persona
from lunamoth import live2d
from lunamoth.app import create
from lunamoth.config import Settings
from test_lunamoth_live2d import fake_net

CARDS = Path(__file__).resolve().parents[1] / "cards" / "vesper"
PNG = b"\x89PNG\r\n\x1a\n" + b"0" * 64


def test_brain_rereads_the_persona_file(tmp_path, monkeypatch):
    f = tmp_path / "persona.json"
    monkeypatch.setenv(persona.FILE_ENV, str(f))
    monkeypatch.setenv(persona.ENV, str(CARDS / "vesper.en.json"))
    monkeypatch.delenv(persona.PROMPT_ENV, raising=False)
    # no file yet: the environment's card
    assert persona.apply("You are Freefall.").find("You are Vesper") > 0

    f.write_text(json.dumps({"card": str(CARDS / "vesper.zh.json"), "user": "老板", "prompt": "回答要短。"}))
    got = persona.apply("You are Freefall.")
    assert "老板" in got and "回答要短。" in got and "You are 小荧" in got

    # the next write wins without any restart (cache keyed on mtime and size)
    f.write_text(json.dumps({"card": "", "user": "", "prompt": "Be brief."}))
    assert persona.apply("You are Freefall.") == "Be brief.\n\n---\n\nYou are Freefall."


def test_config_changes_card_model_voice_and_language_live(tmp_path, monkeypatch):
    live2d.download("hiyori", tmp_path, client=fake_net([]))
    live2d.download("mao", tmp_path, client=fake_net([]))
    monkeypatch.setenv("LUNAMOTH_UI_LANG", "en")
    settings = Settings(home=tmp_path, live2d_model="hiyori", tts="silent", card=CARDS / "vesper.en.json")
    app, character = create(settings)
    with TestClient(app) as c, c.websocket_connect("/v1/pet") as pet:
        hello = pet.receive_json()
        assert hello["name"] == "Vesper" and hello["lang"] == "en"
        r = c.post(
            "/v1/config",
            json={"card": str(CARDS / "vesper.zh.json"), "lang": "zh", "live2d_model": "mao", "tts": "fake"},
        )
        assert r.json() == {"ok": True, "name": "小荧", "model": "mao", "tts": "fake"}
        msg = pet.receive_json()
        while msg["type"] != "config":
            msg = pet.receive_json()
        assert msg["name"] == "小荧" and msg["lang"] == "zh" and msg["model"]["url"].startswith("/models/mao/")
        assert character.persona.name == "小荧" and character.director.persona.name == "小荧"
        assert c.get("/v1/status").json()["name"] == "小荧"
        # a card that cannot be read changes nothing
        bad = c.post("/v1/config", json={"card": str(tmp_path / "missing.json")})
        assert bad.status_code == 400 and character.persona.name == "小荧"


def test_macos_say_uses_a_chinese_voice_for_chinese():
    from lunamoth.speech.tts import mac_voice_for

    voices = {"Samantha": "en_US", "Tingting": "zh_CN", "Eddy (Chinese (China mainland))": "zh_CN"}
    assert mac_voice_for("你好，我是小荧。", "", voices) == "Tingting"
    assert mac_voice_for("你好", "Samantha", voices) == "Tingting"  # an English voice would skip it all
    assert mac_voice_for("你好", "Eddy (Chinese (China mainland))", voices) == "Eddy (Chinese (China mainland))"
    assert mac_voice_for("Hello there", "Samantha", voices) == "Samantha"
    assert mac_voice_for("Hello", "", voices) == ""
    assert mac_voice_for("你好", "", {"Samantha": "en_US"}) == ""  # no Chinese voice: leave it to say
