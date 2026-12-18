"""Settings, read from the environment (LUNAMOTH_*), with CLI overrides."""

from __future__ import annotations

import os
from dataclasses import dataclass, field, replace
from pathlib import Path

DEFAULT_PORT = 12393  # the Open-LLM-VTuber frontend's default backend port


@dataclass(frozen=True)
class Settings:
    host: str = "127.0.0.1"
    port: int = DEFAULT_PORT
    # A SillyTavern card (.json or .png). None: the built-in LunaMoth persona.
    card: Path | None = None
    # silent | fake | macos-say | openai-compat
    tts: str = "fake"
    tts_base_url: str = "https://api.openai.com/v1"
    tts_model: str = ""
    tts_voice: str = ""
    tts_key_env: str = "LUNAMOTH_TTS_API_KEY"
    # An Open-LLM-VTuber checkout: its frontend/, live2d-models/ and model_dict.json are served as the stage.
    olv_dir: Path | None = None
    # A model id from `lunamoth live2d list` (LUNAMOTH_HOME/live2d-models), else one from olv_dir.
    live2d_model: str = "hiyori"
    # Where downloaded Live2D models and the Cubism Core live (live2d.home() when None).
    home: Path | None = None
    # Canned spoken acknowledgements when a task starts and finishes. Off by
    # default: the character only says what the model says (the card is the persona).
    acks: bool = False
    # Optional bearer token for the control API and the tap.
    token: str = ""
    extra: dict = field(default_factory=dict)

    @classmethod
    def from_env(cls, env: dict[str, str] | None = None) -> "Settings":
        e = os.environ if env is None else env

        def path(name: str) -> Path | None:
            v = e.get(name, "").strip()
            return Path(v).expanduser() if v else None

        return cls(
            host=e.get("LUNAMOTH_HOST", cls.host),
            port=int(e.get("LUNAMOTH_PORT", cls.port)),
            card=path("LUNAMOTH_CARD"),
            tts=e.get("LUNAMOTH_TTS", cls.tts),
            tts_base_url=e.get("LUNAMOTH_TTS_BASE_URL", cls.tts_base_url),
            tts_model=e.get("LUNAMOTH_TTS_MODEL", cls.tts_model),
            tts_voice=e.get("LUNAMOTH_TTS_VOICE", cls.tts_voice),
            olv_dir=path("LUNAMOTH_OLV_DIR"),
            home=path("LUNAMOTH_HOME"),
            live2d_model=e.get("LUNAMOTH_LIVE2D_MODEL", cls.live2d_model),
            acks=e.get("LUNAMOTH_ACKS", "0") in ("1", "true", "yes", "on"),
            token=e.get("LUNAMOTH_TOKEN", ""),
        )

    def with_overrides(self, **kw) -> "Settings":
        return replace(self, **{k: v for k, v in kw.items() if v is not None})

    @property
    def tap_url(self) -> str:
        """What to put in FREEFALL_CHARACTER_TAP for the brain."""
        q = f"?token={self.token}" if self.token else ""
        return f"ws://{self.host}:{self.port}/v1/tap{q}"
