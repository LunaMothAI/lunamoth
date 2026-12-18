"""freefall.character_tap: what the brain lets the character see, and that it never gets in the way."""

import asyncio
import json

import websockets

from freefall import character_tap as ct


def test_off_by_default(monkeypatch):
    monkeypatch.delenv(ct.ENV, raising=False)
    tap = ct.reset_tap(None)
    assert not tap.enabled
    tap.publish("say", {"text": "hi"})  # no loop needed, nothing queued
    assert tap.queue is None


def test_only_loopback_urls():
    assert ct.loopback_url("ws://127.0.0.1:12393/v1/tap")
    assert ct.loopback_url("ws://localhost:1/x")
    assert ct.loopback_url("ws://[::1]:1/x")
    assert not ct.loopback_url("ws://192.168.1.5:12393/v1/tap")
    assert not ct.loopback_url("http://127.0.0.1:12393/v1/tap")
    assert not ct.CharacterTap("ws://example.com/tap").enabled


def test_sanitize_keeps_only_listed_events_and_fields():
    assert ct.sanitize("say", {"text": "Opening Safari", "extra": 1}) == {"text": "Opening Safari"}
    assert ct.sanitize(
        "task.updated", {"task_id": 3, "state": "done", "title": "t", "notes": ["n"], "routine": {}}
    ) == {
        "task_id": 3,
        "state": "done",
        "title": "t",
    }
    for private in ("ax.query", "media.frame.meta", "confirm.request", "ink.draw", "session.created", "clock.report"):
        assert ct.sanitize(private, {"anything": 1}) is None


def test_commands_lose_their_arguments():
    data = {
        "cmds": [
            {"cmd_id": "1", "line": 'type "hunter2"', "target": {"x": 1, "y": 2, "display": 1}},
            {"cmd_id": "2", "line": "click 640 360", "element": {"table": "t", "n": 3}},
        ]
    }
    out = ct.sanitize("computer.commands", data)
    assert out == {"cmds": [{"verb": "type", "target": {"x": 1, "y": 2}}, {"verb": "click"}]}
    assert "hunter2" not in json.dumps(out)


def test_publish_reaches_a_listener_and_survives_no_listener():
    async def main():
        got = []

        async def handler(ws):
            async for frame in ws:
                got.append(json.loads(frame))

        async with websockets.serve(handler, "127.0.0.1", 0) as server:
            port = server.sockets[0].getsockname()[1]
            tap = ct.CharacterTap(f"ws://127.0.0.1:{port}/v1/tap")
            tap.publish("say", {"text": "你好"})
            tap.publish("ax.query", {"secret": "x"})  # filtered
            tap.publish("computer.label.updated", {"label": "Working"})
            for _ in range(100):
                if len(got) >= 2:
                    break
                await asyncio.sleep(0.02)
            await tap.close()
        assert [g["type"] for g in got] == ["say", "computer.label.updated"]
        assert got[0]["data"] == {"text": "你好"}

        # Nobody listening: publish still returns at once and the queue is bounded.
        tap = ct.CharacterTap("ws://127.0.0.1:9/v1/tap")
        for i in range(ct.QUEUE_MAX + 50):
            tap.publish("say", {"text": str(i)})
        assert tap.queue.qsize() <= ct.QUEUE_MAX
        assert tap.dropped >= 50
        await tap.close()

    asyncio.run(main())


def test_session_emit_feeds_the_tap(monkeypatch):
    from freefall.server import session as session_mod

    seen = []

    class Spy:
        def publish(self, kind, data):
            seen.append((kind, data))

    monkeypatch.setattr(session_mod, "get_character_tap", lambda: Spy())

    class FakeSession:
        ws = None

    asyncio.run(session_mod.Session.emit(FakeSession(), "say", text="hi"))
    assert seen == [("say", {"text": "hi"})]


def test_stale_events_are_not_replayed(monkeypatch):
    """Events queued while no character was listening are dropped, not spoken late."""

    async def main():
        got = []
        now = [1000.0]
        monkeypatch.setattr(ct, "_now", lambda: now[0])
        tap = ct.CharacterTap("ws://127.0.0.1:9/v1/tap")  # nobody there yet
        tap.publish("say", {"text": "old"})
        now[0] += ct.STALE_SECONDS + 1
        tap.publish("say", {"text": "fresh"})
        await tap.close()

        async def handler(ws):
            async for frame in ws:
                got.append(json.loads(frame)["data"]["text"])

        async with websockets.serve(handler, "127.0.0.1", 0) as server:
            tap.url = f"ws://127.0.0.1:{server.sockets[0].getsockname()[1]}/v1/tap"
            tap._ensure_started()
            for _ in range(100):
                if got:
                    break
                await asyncio.sleep(0.02)
            await tap.close()
        assert got == ["fresh"]
        assert tap.dropped == 1

    asyncio.run(main())
