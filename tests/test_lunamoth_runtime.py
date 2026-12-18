"""LunaMoth end to end, without a model: Speaker, the OLV stage protocol,
the control API, the MCP tools, and a real Freefall tap into a real server."""

import asyncio
import json
import socket
import threading
import time

import httpx
import pytest
import uvicorn
import websockets
from starlette.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from lunamoth.app import build_app, create
from lunamoth.config import Settings
from lunamoth.director import Speak
from lunamoth.mcp_server import build as build_mcp
from lunamoth.persona import Persona
from lunamoth.runtime import Character
from lunamoth.speech.speaker import Speaker
from lunamoth.speech.tts import FakeTTS, OpenAICompatTTS, SilentTTS, TTSError, make_tts
from lunamoth.stage import RecordingStage


# -- speaker -------------------------------------------------------------------


class SlowTTS(SilentTTS):
    def __init__(self, delay=0.05):
        self.delay = delay
        self.calls = []

    async def synthesize(self, text, *, emotion=None):
        self.calls.append(text)
        await asyncio.sleep(self.delay)
        return await super().synthesize(text)


def test_speaker_plays_in_order():
    async def main():
        stage = RecordingStage(play_seconds=0.02)
        sp = Speaker(SlowTTS(0.01), stage)
        for t in ("一", "二", "三"):
            sp.say(Speak(t))
        await sp.idle()
        await sp.stop()
        return stage.events, sp.history

    events, history = asyncio.run(main())
    assert [e[1] for e in events] == ["一", "二", "三"]
    assert [h.interrupted for h in history] == [False, False, False]


def test_interrupt_cuts_the_line_and_drops_the_queue():
    async def main():
        stage = RecordingStage(play_seconds=5)
        sp = Speaker(SlowTTS(0.0), stage)
        for t in ("long line", "next", "after"):
            sp.say(Speak(t))
        while not stage.events:
            await asyncio.sleep(0.01)
        await sp.interrupt("user speaking")
        await sp.idle(2)
        sp.say(Speak("fresh"))
        stage.play_seconds = 0
        await sp.idle(2)
        await sp.stop()
        return stage.events, sp.history

    events, history = asyncio.run(main())
    played = [e[1] for e in events if e[0] == "play"]
    assert played == ["long line", "fresh"]
    assert ("interrupt",) in events
    assert history[0].interrupted and not history[-1].interrupted


def test_full_queue_drops_lines():
    async def main():
        sp = Speaker(SlowTTS(1), RecordingStage(), max_queue=2)
        ok = [sp.say(Speak(str(i))) for i in range(6)]
        await sp.stop()
        return ok

    assert asyncio.run(main()).count(False) >= 3


# -- tts -----------------------------------------------------------------------


def test_make_tts_and_openai_compat():
    assert make_tts(Settings(tts="fake")).name == "fake"
    with pytest.raises(TTSError):
        make_tts(Settings(tts="nope"))
    with pytest.raises(TTSError):
        make_tts(Settings(tts="openai-compat"))  # no model or voice

    seen = {}

    def handler(req: httpx.Request):
        seen.update(json.loads(req.content), auth=req.headers.get("authorization"), url=str(req.url))
        from lunamoth.speech.audio import silence

        return httpx.Response(200, content=silence(0.5).wav)

    async def main():
        client = httpx.AsyncClient(transport=httpx.MockTransport(handler))
        tts = OpenAICompatTTS("https://tts.example/v1/", "tts-1", "nova", "k", client=client)
        clip = await tts.synthesize("你好")
        await client.aclose()
        return clip

    clip = asyncio.run(main())
    assert clip.seconds == pytest.approx(0.5)
    assert seen["url"] == "https://tts.example/v1/audio/speech"
    assert (seen["model"], seen["voice"], seen["input"], seen["auth"]) == ("tts-1", "nova", "你好", "Bearer k")


# -- the OLV stage over the app ------------------------------------------------


@pytest.fixture
def olv_dir(tmp_path):
    (tmp_path / "frontend").mkdir()
    (tmp_path / "frontend" / "index.html").write_text("<html>olv</html>")
    (tmp_path / "live2d-models" / "m").mkdir(parents=True)
    (tmp_path / "live2d-models" / "m" / "m.model3.json").write_text("{}")
    (tmp_path / "model_dict.json").write_text(
        json.dumps([{"name": "m", "url": "/live2d-models/m/m.model3.json", "emotionMap": {"neutral": 0, "joy": 3}}])
    )
    return tmp_path


def receive_until(ws, kind, text=None, limit=20):
    seen = []
    for _ in range(limit):
        msg = ws.receive_json()
        seen.append(msg)
        if msg.get("type") == kind and (text is None or msg.get("text") == text):
            return msg, seen
    raise AssertionError(f"no {kind} in {[m.get('type') for m in seen]}")


def test_frontend_handshake_static_files_and_a_spoken_line(olv_dir):
    app, character = create(Settings(olv_dir=olv_dir, live2d_model="m", tts="fake"))
    with TestClient(app) as c:
        assert "olv" in c.get("/").text
        assert c.get("/live2d-models/m/m.model3.json").status_code == 200
        with c.websocket_connect("/client-ws") as ws:
            assert ws.receive_json() == {"type": "full-text", "text": "Connection established"}
            conf = ws.receive_json()
            assert conf["type"] == "set-model-and-conf" and conf["model_info"]["name"] == "m"
            assert conf["conf_name"] == "LunaMoth"
            ws.send_json({"type": "fetch-history-list"})
            assert ws.receive_json() == {"type": "history-list", "histories": []}

            r = c.post("/v1/say", json={"text": "[joy] 好了，打开了。"})
            assert r.json() == {"queued": True, "text": "好了，打开了。", "emotion": "joy"}
            assert ws.receive_json() == {"type": "control", "text": "conversation-chain-start"}
            audio = ws.receive_json()
            assert audio["type"] == "audio" and audio["audio"] and max(audio["volumes"]) == 1.0
            assert audio["display_text"]["text"] == "好了，打开了。"
            assert audio["actions"] == {"expressions": [3]}
            assert ws.receive_json() == {"type": "backend-synth-complete"}
            ws.send_json({"type": "frontend-playback-complete"})
            assert ws.receive_json() == {"type": "force-new-message"}
            assert ws.receive_json() == {"type": "control", "text": "conversation-chain-end"}

            assert c.post("/v1/emote", json={"emotion": "joy"}).json() == {"ok": True}
            msg = ws.receive_json()
            assert msg["audio"] is None and msg["actions"] == {"expressions": [3]}

            c.post("/v1/interrupt")
            msg, _ = receive_until(ws, "interrupt-signal")
        st = c.get("/v1/status").json()
        assert st["name"] == "LunaMoth" and st["lines"] == 1


def test_control_api_validates_and_guards(olv_dir):
    app, _ = create(Settings(olv_dir=olv_dir, live2d_model="m", tts="silent", token="s3cret", acks=True))
    with TestClient(app) as c:
        assert c.post("/v1/say", json={"text": "x"}).status_code == 403
        h = {"Authorization": "Bearer s3cret"}
        assert c.post("/v1/say", json={"text": ""}, headers=h).status_code == 400
        assert c.post("/v1/say", json={"text": "x", "emotion": "ecstatic"}, headers=h).status_code == 400
        assert c.post("/v1/emote", json={"emotion": "nope"}, headers=h).status_code == 400
        assert c.post("/v1/event", json={"no": "type"}, headers=h).status_code == 400
        r = c.post(
            "/v1/event",
            json={"type": "task.updated", "data": {"task_id": 1, "state": "active", "title": "t"}},
            headers=h,
        )
        assert r.json() == {"actions": ["Emote", "Speak"]}
        with pytest.raises(WebSocketDisconnect):
            with c.websocket_connect("/v1/tap") as ws:
                ws.receive_text()
        with c.websocket_connect("/v1/tap?token=s3cret") as ws:
            ws.send_text(json.dumps({"type": "say", "data": {"text": "via tap"}}))
        assert c.get("/v1/status", headers=h).json()["by_type"]["say"] == 1


def test_no_frontend_page():
    app, _ = create(Settings(tts="silent"))
    with TestClient(app) as c:
        assert "LUNAMOTH_OLV_DIR" in c.get("/").text


# -- MCP -----------------------------------------------------------------------


def test_mcp_tools_call_the_control_api(olv_dir):
    app, character = create(Settings(olv_dir=olv_dir, live2d_model="m", tts="silent"))

    async def main():
        transport = httpx.ASGITransport(app=app)
        m = build_mcp(Settings(), transport=transport)
        names = sorted(t.name for t in await m.list_tools())
        said = await m.call_tool("lunamoth_say", {"text": "我在这儿", "emotion": "smirk"})
        status = await m.call_tool("lunamoth_status", {})
        return names, said, status

    names, said, status = asyncio.run(main())
    assert names == ["lunamoth_emote", "lunamoth_interrupt", "lunamoth_say", "lunamoth_status"]
    assert "我在这儿" in json.dumps(said, ensure_ascii=False, default=str)
    assert "LunaMoth" in json.dumps(status, default=str)


def test_mcp_says_when_lunamoth_is_not_running():
    def free_port():
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            return s.getsockname()[1]

    from lunamoth.mcp_server import Control

    out = asyncio.run(Control(Settings(port=free_port())).call("GET", "/v1/status"))
    assert "lunamoth serve" in out["error"]


# -- Freefall's tap into a real server -----------------------------------------


def test_freefall_tap_to_live2d_frontend_end_to_end(olv_dir):
    """The real thing minus the model: freefall.character_tap publishes brain
    events, uvicorn serves LunaMoth, a websocket client plays the frontend."""
    from freefall import character_tap as ct

    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    settings = Settings(port=port, olv_dir=olv_dir, live2d_model="m", tts="fake", acks=True)
    app, character = create(settings)
    server = uvicorn.Server(uvicorn.Config(app, host="127.0.0.1", port=port, log_level="warning"))
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    try:
        for _ in range(200):
            if server.started:
                break
            time.sleep(0.02)

        async def main():
            frames = []
            async with websockets.connect(f"ws://127.0.0.1:{port}/client-ws", proxy=None) as front:
                frames.append(json.loads(await front.recv()))
                frames.append(json.loads(await front.recv()))
                tap = ct.CharacterTap(settings.tap_url)
                # What the brain emits during one short task:
                tap.publish("task.updated", {"task_id": 1, "state": "active", "title": "打开设置", "origin": "user"})
                tap.publish("computer.label.updated", {"label": "Working"})
                tap.publish("say", {"text": "设置已经打开了。"})
                tap.publish("ax.query", {"private": True})
                async with asyncio.timeout(10):
                    texts = []
                    while len(texts) < 2:
                        msg = json.loads(await front.recv())
                        frames.append(msg)
                        if msg.get("type") == "audio" and msg.get("audio"):
                            texts.append(msg["display_text"]["text"])
                            await front.send(json.dumps({"type": "frontend-playback-complete"}))
                await tap.close()
            return frames, texts

        frames, texts = asyncio.run(main())
    finally:
        server.should_exit = True
        thread.join(5)
    assert frames[1]["type"] == "set-model-and-conf"
    assert texts == [Persona().lines["ack"][0], "设置已经打开了。"]
    assert character.stats.by_type == {"task.updated": 1, "computer.label.updated": 1, "say": 1}


def test_character_runtime_dispatch():
    async def main():
        stage = RecordingStage()
        ch = Character(Persona(), SilentTTS(), stage)
        await ch.feed({"type": "live.state", "data": {"on": True}})
        await ch.feed({"type": "say", "data": {"text": "只显示"}})
        await ch.feed({"type": "computer.commands", "data": {"cmds": [{"verb": "click", "target": {"x": 1, "y": 2}}]}})
        await ch.feed({"type": "live.activity", "data": {"who": "user", "active": True}})
        await ch.say("api line", "joy")
        await ch.speaker.idle()
        await ch.speaker.stop()
        return stage.events, ch.status()

    events, status = asyncio.run(main())
    assert ("subtitle", "agent", "只显示") in events
    assert ("look", 1.0, 2.0) in events
    assert ("interrupt",) in events
    assert ("play", "api line", "joy") in events
    assert status["live"] is True and status["interrupts"] == 1


def test_build_app_without_serve_stage():
    app = build_app(Settings(), Character(Persona(), FakeTTS(), RecordingStage()))
    with TestClient(app) as c:
        assert c.get("/v1/status").json()["stage_clients"] == 0


# -- the desktop pet's socket ----------------------------------------------------


def test_pet_hello_greeting_speak_report_and_interrupt(olv_dir, tmp_path):
    card = tmp_path / "moth.json"
    card.write_text(
        json.dumps(
            {"spec": "chara_card_v2", "data": {"name": "月蛾", "first_mes": "……{{user}}来了。"}}, ensure_ascii=False
        ),
        encoding="utf-8",
    )
    app, character = create(Settings(olv_dir=olv_dir, live2d_model="m", tts="fake", card=card))
    with TestClient(app) as c:
        assert "pet.js" in c.get("/pet/").text
        assert c.get("/pet/vendor/pixi-6.5.10.min.js").status_code == 200
        with c.websocket_connect("/v1/pet") as pet:
            hello = pet.receive_json()
            assert hello["type"] == "hello" and hello["name"] == "月蛾"
            assert hello["model"]["url"] == "/live2d-models/m/m.model3.json"
            assert hello["greeting"] == "……你来了。"
            greet = pet.receive_json()  # the card's first message, spoken once
            assert greet["type"] == "speak" and greet["text"] == "……你来了。" and greet["audio"]
            pet.send_json({"type": "played", "id": greet["id"]})
            pet.send_json({"type": "state", "live2d": True, "audio": "running", "width": 320})

            c.post("/v1/say", json={"text": "[joy] 好了"})
            line = pet.receive_json()
            assert (line["type"], line["text"], line["expression"]) == ("speak", "好了", 3)
            pet.send_json({"type": "played", "id": line["id"]})

            c.post("/v1/emote", json={"emotion": "joy"})
            assert pet.receive_json() == {"type": "emote", "expression": 3}
            c.post("/v1/event", json={"type": "error", "data": {"code": "x", "message": "boom"}})
            # sadness has no expression in this model: only the bubble; no canned line with acks off
            assert pet.receive_json() == {"type": "bubble", "text": "boom", "role": "system"}
            c.post("/v1/interrupt")
            for _ in range(5):
                if pet.receive_json()["type"] == "interrupt":
                    break
            else:
                raise AssertionError("no interrupt")
            st = c.get("/v1/status").json()
            assert st["pets"] == [{"live2d": True, "audio": "running", "width": 320}]
        with c.websocket_connect("/v1/pet") as again:
            again.receive_json()  # hello; no second greeting
            c.post("/v1/say", json={"text": "第二个"})
            assert again.receive_json()["text"] == "第二个"
