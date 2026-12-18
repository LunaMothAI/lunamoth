"""lunamoth: serve | mcp | say | card | doctor | live2d"""

from __future__ import annotations

import argparse
import asyncio
import json
import logging
import sys
from pathlib import Path

from .config import Settings


def _settings(args) -> Settings:
    s = Settings.from_env()
    return s.with_overrides(
        host=getattr(args, "host", None),
        port=getattr(args, "port", None),
        card=Path(args.card).expanduser() if getattr(args, "card", None) else None,
        tts=getattr(args, "tts", None),
        olv_dir=Path(args.olv_dir).expanduser() if getattr(args, "olv_dir", None) else None,
        live2d_model=getattr(args, "model", None),
    )


def cmd_serve(args) -> int:
    import uvicorn

    from .app import create

    s = _settings(args)
    app, character = create(s)
    print(f"LunaMoth ({character.persona.name}) on http://{s.host}:{s.port}  tts={s.tts}")
    print(f"Point Freefall's brain at it:  FREEFALL_CHARACTER_TAP={s.tap_url}")
    uvicorn.run(app, host=s.host, port=s.port, log_level="warning")
    return 0


def cmd_mcp(args) -> int:
    from .mcp_server import run

    run()
    return 0


def cmd_say(args) -> int:
    from .mcp_server import Control

    body = {"text": args.text, "interrupt": args.interrupt}
    if args.emotion:
        body["emotion"] = args.emotion
    out = asyncio.run(Control(_settings(args)).call("POST", "/v1/say", body))
    print(json.dumps(out, ensure_ascii=False))
    return 1 if "error" in out else 0


def cmd_card(args) -> int:
    from .persona import CardError, Persona, load_card

    try:
        card = load_card(args.path)
    except (OSError, CardError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    p = Persona.from_card(card)
    print(
        json.dumps(
            {
                "name": card.name,
                "spec": card.spec,
                "tags": card.tags,
                "voice": p.voice,
                "emotion_map": p.emotion_map,
                "lines": p.lines,
                "description": card.description[:200],
            },
            ensure_ascii=False,
            indent=2,
        )
    )
    return 0


def cmd_doctor(args) -> int:
    from .persona import CardError, load_persona
    from .speech.tts import TTSError, make_tts

    s = _settings(args)
    problems = []
    try:
        persona = load_persona(s.card)
        print(f"character  {persona.name}" + (f"  ({s.card})" if s.card else "  (built-in persona)"))
    except (OSError, CardError) as e:
        problems.append(f"card: {e}")
        persona = None
    try:
        make_tts(s, persona.voice if persona else "")
        print(f"tts        {s.tts}")
    except TTSError as e:
        problems.append(f"tts: {e}")
    if s.olv_dir is None:
        problems.append("stage: LUNAMOTH_OLV_DIR is not set (no Live2D frontend)")
    else:
        for need in ("frontend/index.html", "model_dict.json", "live2d-models"):
            if not (s.olv_dir / need).exists():
                problems.append(f"stage: {s.olv_dir / need} is missing")
        print(f"stage      {s.olv_dir}  model={s.live2d_model}")
    print(f"tap        FREEFALL_CHARACTER_TAP={s.tap_url}")
    for p in problems:
        print(f"problem    {p}")
    return 1 if problems else 0


def cmd_live2d(args) -> int:
    """list / download / import / remove. With --json, one JSON object per line (the pet reads these)."""
    from . import live2d

    base = Path(args.home).expanduser() if args.home else None

    def emit(obj: dict, text: str) -> None:
        print(json.dumps(obj, ensure_ascii=False) if args.json else text, flush=True)

    try:
        if args.action == "list":
            rows = live2d.listing(base)
            if args.json:
                print(json.dumps(rows, ensure_ascii=False))
            else:
                for r in rows:
                    mark = "*" if r["installed"] else " "
                    print(f"{mark} {r['id']:10} {r['title']:16} {r['mb']:>4} MB  {r['note']}")
                print(f"\n* installed, in {live2d.models_dir(base)}")
            return 0
        if not args.target:
            raise ValueError(f"{args.action} needs a model id or folder")
        if args.action == "download":
            path = live2d.download(
                args.target,
                base,
                progress=lambda mid, i, n: emit(
                    {"event": "progress", "id": mid, "done": i, "total": n}, f"{mid} {i}/{n}"
                ),
            )
            emit({"event": "done", "id": args.target, "path": str(path)}, f"installed {args.target}: {path}")
        elif args.action == "import":
            mid = live2d.import_model(Path(args.target), args.name, base)
            emit({"event": "done", "id": mid}, f"imported as {mid}")
        elif args.action == "remove":
            live2d.remove(args.target, base)
            emit({"event": "done", "id": args.target}, f"removed {args.target}")
        return 0
    except Exception as e:  # report every failure the same way, for the pet and for people
        emit({"event": "error", "message": str(e)}, f"error: {e}")
        return 1


def main(argv: list[str] | None = None) -> int:
    logging.basicConfig(level=logging.INFO, format="%(name)s: %(message)s")
    logging.getLogger("httpx").setLevel(logging.WARNING)
    ap = argparse.ArgumentParser(prog="lunamoth", description="A character on top of Freefall.")
    sub = ap.add_subparsers(dest="cmd", required=True)

    def common(p):
        p.add_argument("--host")
        p.add_argument("--port", type=int)

    p = sub.add_parser("serve", help="run the character server (stage, tap, control API)")
    common(p)
    p.add_argument("--card", help="SillyTavern card (.json or .png)")
    p.add_argument("--tts", choices=["silent", "fake", "macos-say", "openai-compat"])
    p.add_argument("--olv-dir", help="Open-LLM-VTuber checkout with its frontend")
    p.add_argument("--model", help="Live2D model id (lunamoth live2d list)")
    p.set_defaults(fn=cmd_serve)

    p = sub.add_parser("mcp", help="MCP tools over stdio (needs lunamoth serve running)")
    common(p)
    p.set_defaults(fn=cmd_mcp)

    p = sub.add_parser("say", help="make the running character say a line")
    common(p)
    p.add_argument("text")
    p.add_argument("--emotion")
    p.add_argument("--interrupt", action="store_true")
    p.set_defaults(fn=cmd_say)

    p = sub.add_parser("card", help="read a SillyTavern card and show what LunaMoth takes from it")
    p.add_argument("path")
    p.set_defaults(fn=cmd_card)

    p = sub.add_parser("doctor", help="check card, TTS and stage settings")
    common(p)
    p.add_argument("--card")
    p.add_argument("--tts", choices=["silent", "fake", "macos-say", "openai-compat"])
    p.add_argument("--olv-dir")
    p.add_argument("--model")
    p.set_defaults(fn=cmd_doctor)

    p = sub.add_parser("live2d", help="Live2D models: list, download a free sample, import your own, remove")
    p.add_argument("action", choices=["list", "download", "import", "remove"])
    p.add_argument("target", nargs="?", help="model id (download/remove) or a folder with a .model3.json (import)")
    p.add_argument("--name", help="id for an imported model")
    p.add_argument("--home", help="where models live (default: LUNAMOTH_HOME)")
    p.add_argument("--json", action="store_true", help="JSON lines, for the pet app")
    p.set_defaults(fn=cmd_live2d)

    args = ap.parse_args(argv)
    return args.fn(args)


if __name__ == "__main__":
    sys.exit(main())
