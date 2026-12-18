"""Text to speech backends. Each turns one line into a WAV clip.

- silent:        silence as long as the line would take (headless tests)
- fake:          a near-silent murmur so the mouth moves; no model, no network (default)
- macos-say:     the system voice (/usr/bin/say); nothing downloaded
- openai-compat: POST {base}/audio/speech, the OpenAI shape many services copy

An OpenRouter backend comes with the key (see docs/lunamoth/ROADMAP.md).
"""

from __future__ import annotations

import asyncio
import os
import shutil
import tempfile
from pathlib import Path
from typing import Protocol

import httpx

from .audio import Clip, clip_from_wav, murmur, silence, estimate_seconds


class TTSError(RuntimeError):
    pass


class TTS(Protocol):
    name: str

    async def synthesize(self, text: str, *, emotion: str | None = None) -> Clip: ...


class SilentTTS:
    name = "silent"

    async def synthesize(self, text: str, *, emotion: str | None = None) -> Clip:
        return silence(estimate_seconds(text))


class FakeTTS:
    name = "fake"

    async def synthesize(self, text: str, *, emotion: str | None = None) -> Clip:
        return murmur(text)


class MacSayTTS:
    name = "macos-say"

    def __init__(self, voice: str = "", rate: int = 22_050):
        self.voice, self.rate = voice, rate

    async def synthesize(self, text: str, *, emotion: str | None = None) -> Clip:
        say = shutil.which("say")
        if not say:
            raise TTSError("macos-say needs /usr/bin/say (macOS only)")
        with tempfile.TemporaryDirectory(prefix="lunamoth-say-") as d:
            out = Path(d) / "line.wav"
            args = [say, "-o", str(out), "--file-format=WAVE", f"--data-format=LEI16@{self.rate}"]
            if self.voice:
                args += ["-v", self.voice]
            proc = await asyncio.create_subprocess_exec(
                *args, "--", text, stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.PIPE
            )
            _, err = await proc.communicate()
            if proc.returncode != 0:
                raise TTSError(f"say failed: {err.decode(errors='replace').strip()}")
            return clip_from_wav(out.read_bytes())


class OpenAICompatTTS:
    name = "openai-compat"

    def __init__(self, base_url: str, model: str, voice: str, api_key: str, *, client: httpx.AsyncClient | None = None):
        if not model or not voice:
            raise TTSError("openai-compat TTS needs LUNAMOTH_TTS_MODEL and LUNAMOTH_TTS_VOICE")
        self.url = base_url.rstrip("/") + "/audio/speech"
        self.model, self.voice, self.key = model, voice, api_key
        self.client = client

    async def synthesize(self, text: str, *, emotion: str | None = None) -> Clip:
        body = {"model": self.model, "voice": self.voice, "input": text, "response_format": "wav"}
        headers = {"Authorization": f"Bearer {self.key}"} if self.key else {}
        client = self.client or httpx.AsyncClient(timeout=30)
        try:
            r = await client.post(self.url, json=body, headers=headers)
        finally:
            if self.client is None:
                await client.aclose()
        if r.status_code != 200:
            raise TTSError(f"TTS {r.status_code}: {r.text[:200]}")
        return clip_from_wav(r.content)


def make_tts(settings, persona_voice: str = "") -> TTS:
    kind = settings.tts
    voice = settings.tts_voice or persona_voice
    if kind == "silent":
        return SilentTTS()
    if kind == "fake":
        return FakeTTS()
    if kind == "macos-say":
        return MacSayTTS(voice)
    if kind == "openai-compat":
        return OpenAICompatTTS(
            settings.tts_base_url, settings.tts_model, voice, os.environ.get(settings.tts_key_env, "")
        )
    raise TTSError(f"unknown TTS backend {kind!r}: silent, fake, macos-say or openai-compat")
