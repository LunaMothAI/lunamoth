"""The LunaMoth server: one loopback port for everything.

/                 the Live2D frontend (Open-LLM-VTuber's prebuilt web UI)
/live2d-models/   its models
/client-ws        the frontend's socket (lunamoth.stage.olv)
/v1/tap           Freefall's character tap (FREEFALL_CHARACTER_TAP)
/v1/say           POST {"text", "emotion"?, "interrupt"?}
/v1/emote         POST {"emotion"}
/v1/interrupt     POST
/v1/event         POST a brain-shaped event, as if it came from the tap (dev)
/v1/status        GET
"""

from __future__ import annotations

import contextlib
import dataclasses
import hmac
import json
import logging
import os
import re
from collections.abc import Awaitable, Callable
from pathlib import Path

from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import HTMLResponse, JSONResponse
from starlette.routing import Mount, Route, WebSocketRoute
from starlette.staticfiles import StaticFiles
from starlette.websockets import WebSocket, WebSocketDisconnect

from . import emotion as emo
from . import live2d
from .config import Settings
from .persona import load_persona
from .runtime import Character
from .speech.tts import make_tts
from .stage.olv import OLVStage, load_model_info
from .stage.pet import CompositeStage, PetStage

PET_WEB = Path(__file__).parent / "pet_web"

log = logging.getLogger("lunamoth.app")

LOOPBACK = {"127.0.0.1", "::1", "localhost", "testclient"}

NO_FRONTEND = """<!doctype html><meta charset=utf-8><title>LunaMoth</title>
<body style="font-family:system-ui;max-width:40em;margin:4em auto;line-height:1.5">
<h1>LunaMoth is running</h1>
<p>No Live2D frontend is configured. Set <code>LUNAMOTH_OLV_DIR</code> to an
Open-LLM-VTuber checkout (with its <code>frontend</code> submodule) and restart.</p>
<p>Status: <a href="/v1/status">/v1/status</a></p></body>"""


Reconfigure = Callable[[dict], Awaitable[dict]]


def build_app(settings: Settings, character: Character, reconfigure: Reconfigure | None = None) -> Starlette:
    stage = character.stage

    def allowed(conn) -> bool:
        host = conn.client.host if conn.client else ""
        if host not in LOOPBACK:
            return False
        if not settings.token:
            return True
        auth = conn.headers.get("authorization", "")
        given = auth[7:] if auth.lower().startswith("bearer ") else conn.query_params.get("token", "")
        return hmac.compare_digest(given, settings.token)

    async def body(request: Request) -> dict:
        try:
            data = await request.json()
        except (ValueError, json.JSONDecodeError):
            return {}
        return data if isinstance(data, dict) else {}

    def denied() -> JSONResponse:
        return JSONResponse({"error": "forbidden"}, status_code=403)

    async def say(request: Request):
        if not allowed(request):
            return denied()
        d = await body(request)
        text = str(d.get("text", "")).strip()
        if not text:
            return JSONResponse({"error": "text is required"}, status_code=400)
        em = d.get("emotion")
        if em is not None and em not in emo.EMOTIONS:
            return JSONResponse({"error": f"emotion must be one of {', '.join(emo.EMOTIONS)}"}, status_code=400)
        line = await character.say(text, em, bool(d.get("interrupt")))
        return JSONResponse(
            {"queued": line is not None, "text": line.text if line else "", "emotion": line.emotion if line else None}
        )

    async def emote(request: Request):
        if not allowed(request):
            return denied()
        em = (await body(request)).get("emotion")
        if em not in emo.EMOTIONS:
            return JSONResponse({"error": f"emotion must be one of {', '.join(emo.EMOTIONS)}"}, status_code=400)
        await stage.emote(em)
        return JSONResponse({"ok": True})

    async def interrupt(request: Request):
        if not allowed(request):
            return denied()
        await character.speaker.interrupt("api")
        return JSONResponse({"ok": True})

    async def event(request: Request):
        if not allowed(request):
            return denied()
        d = await body(request)
        if "type" not in d:
            return JSONResponse({"error": "an event has a type"}, status_code=400)
        actions = await character.feed(d)
        return JSONResponse({"actions": [type(a).__name__ for a in actions]})

    async def config(request: Request):
        """New settings from the pet app, applied without a restart (card, name, language, model, voice)."""
        if not allowed(request):
            return denied()
        if reconfigure is None:
            return JSONResponse({"error": "this server cannot change its settings"}, status_code=501)
        try:
            return JSONResponse(await reconfigure(await body(request)))
        except Exception as e:  # a bad card or voice: keep what we had, say why
            log.warning("settings not applied: %s", e)
            return JSONResponse({"error": str(e)}, status_code=400)

    async def status(request: Request):
        if not allowed(request):
            return denied()
        return JSONResponse(character.status())

    async def tap(ws: WebSocket):
        if not allowed(ws):
            await ws.close(code=4403)
            return
        await ws.accept()
        try:
            while True:
                try:
                    msg = json.loads(await ws.receive_text())
                except ValueError:
                    continue
                if isinstance(msg, dict):
                    await character.feed(msg)
        except WebSocketDisconnect:
            pass

    async def no_frontend(request: Request):
        return HTMLResponse(NO_FRONTEND)

    routes: list = [
        Route("/v1/say", say, methods=["POST"]),
        Route("/v1/emote", emote, methods=["POST"]),
        Route("/v1/interrupt", interrupt, methods=["POST"]),
        Route("/v1/event", event, methods=["POST"]),
        Route("/v1/status", status, methods=["GET"]),
        Route("/v1/config", config, methods=["POST"]),
        WebSocketRoute("/v1/tap", tap),
    ]
    for sub in getattr(stage, "stages", (stage,)):
        if isinstance(sub, PetStage):
            routes.append(WebSocketRoute("/v1/pet", sub.serve))
        elif hasattr(sub, "serve"):
            routes.append(WebSocketRoute("/client-ws", sub.serve))
    routes.append(Mount("/pet", StaticFiles(directory=PET_WEB, html=True), name="pet"))
    olv = settings.olv_dir
    base = settings.home or live2d.home()
    live2d.models_dir(base).mkdir(parents=True, exist_ok=True)
    routes.append(Mount("/models", StaticFiles(directory=live2d.models_dir(base)), name="models"))
    if live2d.core_path(base).is_file():
        routes.append(Mount("/libs", StaticFiles(directory=live2d.core_path(base).parent), name="libs"))
    elif olv and (olv / "frontend" / "libs").is_dir():
        routes.append(Mount("/libs", StaticFiles(directory=olv / "frontend" / "libs"), name="libs"))
    if olv and (olv / "live2d-models").is_dir():
        routes.append(Mount("/live2d-models", StaticFiles(directory=olv / "live2d-models"), name="live2d"))
    if olv and (olv / "backgrounds").is_dir():
        routes.append(Mount("/bg", StaticFiles(directory=olv / "backgrounds"), name="backgrounds"))
    if olv and (olv / "frontend" / "index.html").is_file():
        routes.append(Mount("/", StaticFiles(directory=olv / "frontend", html=True), name="frontend"))
    else:
        routes.append(Route("/", no_frontend))

    @contextlib.asynccontextmanager
    async def lifespan(app):
        character.speaker.start()
        try:
            yield
        finally:
            await character.speaker.stop()

    return Starlette(routes=routes, lifespan=lifespan)


_STAGE_DIRECTION = re.compile(r"^\s*[（(][^（()）]*[)）]\s*$")


def spoken_greeting(text: str) -> str:
    """first_mes without its stage directions: lines that are only "(...)" are scenery, not speech."""
    lines = [ln for ln in text.splitlines() if not _STAGE_DIRECTION.match(ln)]
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()


def resolve_model(settings: Settings) -> dict:
    """The chosen model: a downloaded or imported one first, then Open-LLM-VTuber's, then any we have."""
    base = settings.home or live2d.home()
    got = live2d.model_info(settings.live2d_model, base)
    if got:
        return got
    if settings.olv_dir and settings.live2d_model in {m.get("name") for m in _olv_models(settings.olv_dir)}:
        return load_model_info(settings.olv_dir, settings.live2d_model)
    for mid in live2d.installed(base):
        log.warning("Live2D model %r is not installed; showing %r", settings.live2d_model, mid)
        return live2d.model_info(mid, base) or {}
    if settings.olv_dir:
        return load_model_info(settings.olv_dir, settings.live2d_model)
    log.warning("no Live2D model installed (lunamoth live2d download %s); showing the built-in moth", live2d.DEFAULT)
    return {}


def _olv_models(olv: Path) -> list[dict]:
    try:
        got = json.loads((olv / "model_dict.json").read_text(encoding="utf-8"))
        return got if isinstance(got, list) else []
    except (OSError, ValueError):
        return []


def ui_language() -> str:
    """The pet's interface language: LUNAMOTH_UI_LANG, else the system's (LANG)."""
    lang = (os.environ.get("LUNAMOTH_UI_LANG") or os.environ.get("LANG") or "zh").lower()
    return "zh" if lang.startswith("zh") or lang in ("", "c", "posix") else "en"


def _greeting(persona, user: str, lang: str) -> str:
    """The card's first message as she says it, with {{char}} and {{user}} filled in."""
    user = user or (persona.card.user_name if persona.card else "") or ("你" if lang == "zh" else "you")
    text = spoken_greeting(persona.card.first_mes if persona.card else "")
    return text.replace("{{char}}", persona.name).replace("{{user}}", user).strip()


def create(settings: Settings | None = None) -> tuple[Starlette, Character]:
    """The desktop pet (/v1/pet) and the Open-LLM-VTuber web frontend (/client-ws), both fed the same lines."""
    settings = settings or Settings.from_env()
    persona = load_persona(settings.card)
    model = resolve_model(settings)
    lang = ui_language()
    user = os.environ.get("LUNAMOTH_USER", "").strip()
    pet = PetStage(
        model, name=persona.name, emotion_map=persona.emotion_map, greeting=_greeting(persona, user, lang), lang=lang
    )
    web = OLVStage(model, name=persona.name, emotion_map=persona.emotion_map)
    stage = CompositeStage(pet, web)
    character = Character(persona, make_tts(settings, persona.voice), stage, acks=settings.acks)
    now = {"settings": settings, "user": user, "lang": lang}

    async def typed(text: str) -> None:
        log.info("typed to the character: %s", text)
        await stage.subtitle(text, "user")

    async def greet() -> None:
        # One bubble per paragraph: a long first_mes stays readable on a small pet.
        for part in (p.strip() for p in (pet.greeting or "").split("\n\n")):
            if part:
                await character.say(part)

    async def reconfigure(d: dict) -> dict:
        """Apply what changed. Keys: card, user, lang, live2d_model, tts, tts_base_url, tts_model, tts_voice, tts_key."""
        old: Settings = now["settings"]
        changes: dict = {}
        if "card" in d:
            changes["card"] = Path(str(d["card"])).expanduser() if str(d["card"] or "").strip() else None
        for key in ("live2d_model", "tts"):
            if key in d and str(d[key] or "").strip():
                changes[key] = str(d[key]).strip()
        for key in ("tts_model", "tts_voice"):  # may be cleared: "" = the engine's own choice
            if key in d:
                changes[key] = str(d[key] or "").strip()
        if "tts_base_url" in d:
            changes["tts_base_url"] = str(d["tts_base_url"] or "").strip() or Settings.tts_base_url
        if "tts_key" in d:
            os.environ[old.tts_key_env] = str(d["tts_key"] or "")
        new = dataclasses.replace(old, **changes)
        persona = load_persona(new.card) if new.card != old.card else character.persona
        voice_changed = "tts_key" in d or any(
            getattr(new, k) != getattr(old, k) for k in ("tts", "tts_base_url", "tts_model", "tts_voice")
        )
        tts = make_tts(new, persona.voice) if voice_changed or persona is not character.persona else None
        now["settings"] = new
        if "user" in d:
            now["user"] = str(d["user"] or "").strip()
        if d.get("lang") in ("zh", "en"):
            now["lang"] = d["lang"]
        character.use(persona, tts)
        model = resolve_model(new)
        web.name, web.model_info = persona.name, model or web.model_info
        web.emotion_map = {**((model or {}).get("emotionMap") or {}), **persona.emotion_map}
        await pet.update(
            name=persona.name,
            model_info=model,
            emotion_map=persona.emotion_map,
            greeting=_greeting(persona, now["user"], now["lang"]),
            lang=now["lang"],
        )
        return {
            "ok": True,
            "name": persona.name,
            "model": (model or {}).get("name"),
            "tts": getattr(character.speaker.tts, "name", "?"),
        }

    pet.on_user_text = web.on_user_text = typed
    pet.on_first_client = greet
    return build_app(settings, character, reconfigure), character
