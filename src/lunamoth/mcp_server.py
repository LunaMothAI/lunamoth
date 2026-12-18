"""`lunamoth mcp`: the character as MCP tools, over stdio.

Any agent can make LunaMoth speak or change her face while it works: Claude
Code, Codex or Cursor next to `freefall mcp`, or a Freefall planner that is
told to use these tools. The tools call the running `lunamoth serve` over its
loopback control API, so start that first.
"""

from __future__ import annotations

import os
from typing import Literal

import httpx
from mcp.server.fastmcp import FastMCP

from .config import Settings

Emotion = Literal["neutral", "joy", "sadness", "anger", "fear", "surprise", "disgust", "smirk", "thinking"]


class Control:
    def __init__(self, settings: Settings, transport: httpx.AsyncBaseTransport | None = None):
        host = "127.0.0.1" if settings.host in ("0.0.0.0", "::") else settings.host
        self.base = f"http://{host}:{settings.port}"
        self.headers = {"Authorization": f"Bearer {settings.token}"} if settings.token else {}
        self.transport = transport

    async def call(self, method: str, path: str, body: dict | None = None) -> dict:
        async with httpx.AsyncClient(base_url=self.base, transport=self.transport, timeout=10, trust_env=False) as c:
            try:
                r = await c.request(method, path, json=body, headers=self.headers)
            except httpx.TransportError as e:
                return {
                    "error": f"LunaMoth is not running at {self.base} ({type(e).__name__}). Start it with: lunamoth serve"
                }
        try:
            data = r.json()
        except ValueError:
            data = {"error": r.text[:200]}
        if r.status_code != 200:
            data.setdefault("error", f"HTTP {r.status_code}")
        return data


def build(settings: Settings | None = None, transport: httpx.AsyncBaseTransport | None = None) -> FastMCP:
    settings = settings or Settings.from_env()
    ctl = Control(settings, transport)
    m = FastMCP("lunamoth")

    @m.tool()
    async def lunamoth_say(text: str, emotion: Emotion | None = None, interrupt: bool = False) -> dict:
        """Say one short line out loud as the character, shown with lip sync on the avatar.
        Use for talking to the user while you work, instead of writing on screen. Keep it
        to one or two sentences. interrupt=true cuts off whatever she is saying now."""
        body: dict = {"text": text, "interrupt": interrupt}
        if emotion:
            body["emotion"] = emotion
        return await ctl.call("POST", "/v1/say", body)

    @m.tool()
    async def lunamoth_emote(emotion: Emotion) -> dict:
        """Change the character's facial expression without speaking."""
        return await ctl.call("POST", "/v1/emote", {"emotion": emotion})

    @m.tool()
    async def lunamoth_interrupt() -> dict:
        """Stop the character talking and drop every queued line."""
        return await ctl.call("POST", "/v1/interrupt")

    @m.tool()
    async def lunamoth_status() -> dict:
        """Who the character is, whether she is speaking, and how many lines are queued."""
        return await ctl.call("GET", "/v1/status")

    return m


def run() -> None:
    os.environ.setdefault("FASTMCP_LOG_LEVEL", "WARNING")
    build().run("stdio")
