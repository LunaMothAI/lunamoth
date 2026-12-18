"""WAV helpers: build clips, measure them, and the per-slice loudness that
moves a Live2D mouth (Open-LLM-VTuber's `volumes`)."""

from __future__ import annotations

import io
import math
import re
import sys
import wave
from array import array
from dataclasses import dataclass

SLICE_MS = 20


@dataclass(frozen=True)
class Clip:
    wav: bytes
    sample_rate: int
    seconds: float


def pcm16_to_wav(pcm: bytes, rate: int, channels: int = 1) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(channels)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(pcm)
    return buf.getvalue()


def clip_from_wav(wav_bytes: bytes) -> Clip:
    with wave.open(io.BytesIO(wav_bytes), "rb") as w:
        frames, rate = w.getnframes(), w.getframerate()
    return Clip(wav_bytes, rate, frames / rate if rate else 0.0)


def _samples(wav_bytes: bytes) -> tuple[array, int]:
    """Mono 16-bit samples and the rate."""
    with wave.open(io.BytesIO(wav_bytes), "rb") as w:
        if w.getsampwidth() != 2:
            raise ValueError("only 16-bit PCM WAV is supported")
        ch, rate, raw = w.getnchannels(), w.getframerate(), w.readframes(w.getnframes())
    s = array("h")
    s.frombytes(raw)
    if sys.byteorder == "big":
        s.byteswap()
    if ch > 1:
        s = array("h", s[::ch])
    return s, rate


def volumes(wav_bytes: bytes, slice_ms: int = SLICE_MS) -> list[float]:
    """RMS per slice, normalised so the loudest slice is 1.0 (all zeros for silence)."""
    s, rate = _samples(wav_bytes)
    n = max(1, rate * slice_ms // 1000)
    rms = []
    for i in range(0, len(s), n):
        chunk = s[i : i + n]
        rms.append(math.sqrt(sum(x * x for x in chunk) / len(chunk)) if chunk else 0.0)
    peak = max(rms, default=0.0)
    return [round(r / peak, 4) for r in rms] if peak > 0 else [0.0] * len(rms)


CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]")
WORD = re.compile(r"[A-Za-z0-9']+")


def estimate_seconds(text: str) -> float:
    """Roughly how long a line takes to say: ~4.5 CJK characters or ~2.8 words a second."""
    return max(0.6, len(CJK.findall(text)) * 0.22 + len(WORD.findall(text)) * 0.36 + 0.2)


def silence(seconds: float, rate: int = 16_000) -> Clip:
    frames = int(seconds * rate)
    return Clip(pcm16_to_wav(b"\x00\x00" * frames, rate), rate, frames / rate)


def murmur(text: str, rate: int = 16_000, amplitude: int = 400) -> Clip:
    """A near-silent stand-in voice (about -38 dBFS) with one bump per syllable,
    so the mouth moves in time with the text while no TTS is configured."""
    seconds = estimate_seconds(text)
    syllables = max(1, len(CJK.findall(text)) + len(WORD.findall(text)))
    frames = int(seconds * rate)
    out = array("h", bytes(2 * frames))
    for i in range(frames):
        t = i / rate
        env = abs(math.sin(math.pi * syllables * t / seconds))
        out[i] = int(amplitude * env * math.sin(2 * math.pi * 180 * t))
    if sys.byteorder == "big":
        out.byteswap()
    return Clip(pcm16_to_wav(out.tobytes(), rate), rate, frames / rate)
