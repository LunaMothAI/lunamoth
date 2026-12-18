"""LunaMoth: cards, emotions, audio and the Director's rules."""

import base64
import json
import struct
import zlib

import pytest

from lunamoth import emotion
from lunamoth.config import Settings
from lunamoth.director import Director, Emote, Interrupt, Look, Speak, Subtitle
from lunamoth.persona import DEFAULT_LINES, CardError, Persona, load_card, load_persona, parse_card
from lunamoth.speech import audio

CARD_V2 = {
    "spec": "chara_card_v2",
    "spec_version": "2.0",
    "data": {
        "name": "LunaMoth",
        "description": "A quiet digital artist.",
        "personality": "quiet",
        "first_mes": "……你来了。",
        "tags": ["artist"],
        "extensions": {
            "lunamoth": {
                "lines": {"ack": ["[smirk] 交给我吧。"], "done": ["好啦。"]},
                "emotion_map": {"thinking": 1},
                "voice": "nova",
            }
        },
    },
}


def png_with(chunks: dict[str, bytes]) -> bytes:
    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    out = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
    for kind, body in chunks.items():
        out += chunk(kind.encode(), body)
    return out + chunk(b"IEND", b"")


# -- cards ---------------------------------------------------------------------


def test_v1_v2_v3_json_cards(tmp_path):
    assert parse_card({"name": "Old", "description": "v1"}).spec == "v1"
    v2 = parse_card(CARD_V2)
    assert (v2.spec, v2.name, v2.tags) == ("v2", "LunaMoth", ["artist"])
    v3 = parse_card({"spec": "chara_card_v3", "data": {"name": "Three"}})
    assert v3.spec == "v3"
    p = tmp_path / "c.json"
    p.write_text(json.dumps(CARD_V2, ensure_ascii=False), encoding="utf-8")
    assert load_card(p).first_mes == "……你来了。"


def test_png_card_prefers_v3(tmp_path):
    v2 = base64.b64encode(json.dumps(CARD_V2).encode())
    v3 = base64.b64encode(json.dumps({"spec": "chara_card_v3", "data": {"name": "V3 wins"}}).encode())
    p = tmp_path / "card.png"
    p.write_bytes(png_with({"tEXt": b"chara\x00" + v2}))
    assert load_card(p).name == "LunaMoth"
    p.write_bytes(png_with({"tEXt": b"chara\x00" + v2, "iTXt": b"ccv3\x00\x00\x00\x00\x00" + v3}))
    assert load_card(p).name == "V3 wins"


@pytest.mark.parametrize("bad", [[], {"spec": "chara_card_v2"}, {"name": "  "}])
def test_bad_cards(bad):
    with pytest.raises(CardError):
        parse_card(bad)


def test_png_without_card(tmp_path):
    p = tmp_path / "plain.png"
    p.write_bytes(png_with({}))
    with pytest.raises(CardError, match="no character card"):
        load_card(p)


def test_persona_takes_lines_voice_and_map_from_the_card(tmp_path):
    p = tmp_path / "c.json"
    p.write_text(json.dumps(CARD_V2), encoding="utf-8")
    persona = load_persona(p)
    assert persona.voice == "nova" and persona.emotion_map == {"thinking": 1}
    assert persona.lines["ack"] == ["[smirk] 交给我吧。"]
    assert persona.lines["error"] == DEFAULT_LINES["error"]  # not in the card: default kept
    assert load_persona(None).name == "LunaMoth"


def test_persona_lines_rotate():
    p = Persona()
    first = [p.line("ack") for _ in range(4)]
    assert first[:3] == DEFAULT_LINES["ack"] and first[3] == DEFAULT_LINES["ack"][0]
    assert Persona(lines={}).line("ack") is None


# -- emotions ------------------------------------------------------------------


def test_tags_and_guesses():
    assert emotion.split_tags("[joy] 好了 [SURPRISE]") == ("好了", ["joy", "surprise"])
    assert emotion.split_tags("[unknown] x") == ("[unknown] x", [])
    assert emotion.guess("抱歉，打不开") == "sadness"
    assert emotion.guess("Done!") == "joy"
    assert emotion.guess("Opening Safari") == "neutral"


def test_expression_index_falls_back():
    m = {"neutral": 0, "joy": 3}
    assert emotion.expression_index("joy", m) == 3
    assert emotion.expression_index("thinking", m) == 0
    assert emotion.expression_index("smirk", m) == 3
    assert emotion.expression_index("anger", m) is None
    assert emotion.expression_index(None, m) is None


# -- audio ---------------------------------------------------------------------


def test_volumes_follow_loudness():
    rate = 16_000
    loud = struct.pack("<h", 10_000) * (rate // 50)
    quiet = struct.pack("<h", 1_000) * (rate // 50)
    wav = audio.pcm16_to_wav(loud + quiet + b"\x00\x00" * (rate // 50), rate)
    assert audio.volumes(wav) == [1.0, 0.1, 0.0]
    assert set(audio.volumes(audio.silence(0.1).wav)) == {0.0}


def test_murmur_moves_the_mouth_and_is_quiet():
    clip = audio.murmur("你好，我是月蛾")
    v = audio.volumes(clip.wav)
    assert max(v) == 1.0 and min(v) < 0.2
    assert clip.seconds == pytest.approx(audio.estimate_seconds("你好，我是月蛾"), abs=0.01)
    assert audio.clip_from_wav(clip.wav).seconds == pytest.approx(clip.seconds, abs=0.01)


# -- director ------------------------------------------------------------------


class Clock:
    def __init__(self):
        self.t = 0.0

    def __call__(self):
        return self.t


def ev(kind, **data):
    return {"type": kind, "data": data}


def test_say_is_spoken_with_its_emotion_and_deduped():
    clock = Clock()
    d = Director(Persona(), clock=clock)
    assert d.handle(ev("say", text="[joy] 打开了")) == [Speak("打开了", "joy", "say")]
    assert d.handle(ev("say", text="[joy] 打开了")) == []
    clock.t = 5
    assert d.handle(ev("say", text="[joy] 打开了")) == [Speak("打开了", "joy", "say")]
    assert d.handle(ev("say", text="   ")) == []


def test_task_lifecycle_acks_once():
    d = Director(Persona())
    out = d.handle(ev("task.updated", task_id=1, state="active", title="t", origin="user"))
    assert out == [Emote("thinking"), Speak(DEFAULT_LINES["ack"][0], "neutral", "ack")]
    assert d.handle(ev("task.updated", task_id=1, state="active", title="t", origin="user")) == [Emote("thinking")]
    assert d.handle(ev("task.updated", task_id=2, state="active", title="t", origin="model")) == [Emote("thinking")]
    out = d.handle(ev("task.updated", task_id=1, state="done", title="t"))
    assert out == [Emote("joy"), Speak(DEFAULT_LINES["done"][0], "joy", "done")]
    assert d.handle(ev("task.updated", task_id=1, state="done", title="t")) == []


def test_stopped_task_interrupts():
    d = Director(Persona())
    out = d.handle(ev("task.updated", task_id=7, state="stopped", title="t"))
    assert out[:2] == [Interrupt("task stopped"), Emote("neutral")]
    assert isinstance(out[2], Speak) and out[2].source == "stopped"


def test_acks_off():
    d = Director(Persona(), acks=False)
    assert d.handle(ev("task.updated", task_id=1, state="active", title="t", origin="user")) == [Emote("thinking")]
    assert d.handle(ev("task.updated", task_id=1, state="done", title="t")) == [Emote("joy")]


def test_live_mode_subtitles_instead_of_speaking_and_barge_in():
    d = Director(Persona())
    d.handle(ev("live.state", on=True, provider="gemini"))
    assert d.handle(ev("say", text="正在打开")) == [Subtitle("正在打开")]
    assert d.handle(ev("task.updated", task_id=1, state="active", title="t", origin="user")) == [Emote("thinking")]
    assert d.handle(ev("live.activity", who="user", active=True)) == [Interrupt("user speaking")]
    assert d.handle(ev("live.activity", who="agent", active=True)) == []
    assert d.handle(ev("live.transcript", role="user", text="打开设置", final=True)) == [Subtitle("打开设置", "user")]
    assert d.handle(ev("live.transcript", role="agent", text="partial", final=False)) == []
    d.handle(ev("live.state", on=False))
    assert d.handle(ev("say", text="好")) == [Speak("好", "neutral", "say")]


def test_labels_commands_errors_and_unknown_events():
    d = Director(Persona())
    assert d.handle(ev("computer.label.updated", label="Working")) == [Emote("thinking")]
    assert d.handle(ev("computer.label.updated", label="Listening")) == []
    assert d.handle(
        ev("computer.commands", cmds=[{"verb": "click", "target": {"x": 10, "y": 20}}, {"verb": "wait"}])
    ) == [Look(10.0, 20.0)]
    out = d.handle(ev("error", code="audio", message="No key"))
    assert out[0] == Emote("sadness") and out[1] == Subtitle("No key", "system") and out[2].source == "error"
    assert d.handle(ev("something.new", x=1)) == []
    assert d.handle({"no": "type"}) == []


def test_settings_from_env(tmp_path):
    s = Settings.from_env(
        {"LUNAMOTH_PORT": "9000", "LUNAMOTH_ACKS": "off", "LUNAMOTH_TOKEN": "abc", "LUNAMOTH_OLV_DIR": str(tmp_path)}
    )
    assert (s.port, s.acks, s.olv_dir) == (9000, False, tmp_path)
    assert s.tap_url == "ws://127.0.0.1:9000/v1/tap?token=abc"
    assert Settings.from_env({}).tts == "fake"
