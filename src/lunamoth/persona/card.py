"""Character cards: the Character Card V2 format (and V1, V3, PNG cards, and
OpenChara's spec-less export, all read the same way).

What LunaMoth reads is deliberately small: the persona fields, first_mes, the
always-on (`constant`) world book entries up to WORLD_LIMIT characters, and
`extensions.chara.user_name`. It does not read alternate_greetings or
keyword-triggered world book entries: no SillyTavern-style prompt assembly.

A PNG card keeps its JSON base64-encoded in a text chunk: `ccv3` (V3) or
`chara` (V1/V2). Both are read; V3 wins when a file has both.

LunaMoth reads its own settings from `data.extensions.lunamoth`, so one card
file carries the persona and how the desktop character behaves:

    "extensions": {"lunamoth": {
        "lines": {"ack": ["嗯，我来。"], "done": ["好了。"], "stopped": [], "error": []},
        "emotion_map": {"thinking": 1},
        "voice": "alloy"
    }}
"""

from __future__ import annotations

import base64
import json
import struct
import zlib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
WORLD_LIMIT = 1500  # characters of always-on world book text, at most


class CardError(ValueError):
    pass


@dataclass
class Card:
    name: str
    description: str = ""
    personality: str = ""
    scenario: str = ""
    first_mes: str = ""
    mes_example: str = ""
    system_prompt: str = ""
    post_history_instructions: str = ""
    creator_notes: str = ""
    tags: list[str] = field(default_factory=list)
    extensions: dict[str, Any] = field(default_factory=dict)
    world: list[str] = field(default_factory=list)
    spec: str = "v1"

    @property
    def user_name(self) -> str:
        """What the card calls the user (OpenChara: extensions.chara.user_name), or ""."""
        chara = self.extensions.get("chara")
        return str(chara.get("user_name") or "").strip() if isinstance(chara, dict) else ""

    @property
    def lunamoth(self) -> dict[str, Any]:
        ext = self.extensions.get("lunamoth")
        return ext if isinstance(ext, dict) else {}

    def lines(self, kind: str) -> list[str]:
        lines = self.lunamoth.get("lines", {})
        got = lines.get(kind) if isinstance(lines, dict) else None
        return [str(x) for x in got] if isinstance(got, list) else []


def _str(d: dict, key: str) -> str:
    v = d.get(key, "")
    return v if isinstance(v, str) else ""


def constant_world(book: Any, limit: int = WORLD_LIMIT) -> list[str]:
    """The enabled, always-on world book entries, in insertion order, within `limit` characters."""
    entries = book.get("entries") if isinstance(book, dict) else None
    if not isinstance(entries, list):
        return []
    keep = [
        e
        for e in entries
        if isinstance(e, dict) and e.get("constant") and e.get("enabled", True) and _str(e, "content").strip()
    ]
    keep.sort(key=lambda e: e.get("insertion_order", 0) if isinstance(e.get("insertion_order"), int) else 0)
    out, used = [], 0
    for e in keep:
        text = _str(e, "content").strip()
        if used + len(text) > limit:
            break
        out.append(text)
        used += len(text)
    return out


def parse_card(obj: Any) -> Card:
    if not isinstance(obj, dict):
        raise CardError("a card is a JSON object")
    spec = obj.get("spec")
    if spec in ("chara_card_v2", "chara_card_v3"):
        data = obj.get("data")
        if not isinstance(data, dict):
            raise CardError(f"{spec} card without a data object")
        version = "v3" if spec == "chara_card_v3" else "v2"
    elif isinstance(obj.get("data"), dict) and not _str(obj, "description"):
        # No spec but a data object: OpenChara's own cards ({"version": "1.0", "name", "data"})
        # and other spec-less V2 exports keep the fields under data.
        data, version = obj["data"], "openchara" if "version" in obj else "v2"
    else:
        data, version = obj, "v1"
    name = _str(data, "name").strip()
    if not name:
        raise CardError("the card has no name")
    tags = data.get("tags") if isinstance(data.get("tags"), list) else []
    ext = data.get("extensions") if isinstance(data.get("extensions"), dict) else {}
    return Card(
        name=name,
        description=_str(data, "description"),
        personality=_str(data, "personality"),
        scenario=_str(data, "scenario"),
        first_mes=_str(data, "first_mes"),
        mes_example=_str(data, "mes_example"),
        system_prompt=_str(data, "system_prompt"),
        post_history_instructions=_str(data, "post_history_instructions"),
        creator_notes=_str(data, "creator_notes"),
        tags=[str(t) for t in tags],
        extensions=ext,
        world=constant_world(data.get("character_book")),
        spec=version,
    )


def png_text_chunks(blob: bytes) -> dict[str, str]:
    """tEXt, zTXt and iTXt chunks of a PNG, keyword -> text."""
    if not blob.startswith(PNG_MAGIC):
        raise CardError("not a PNG file")
    out: dict[str, str] = {}
    pos = len(PNG_MAGIC)
    while pos + 8 <= len(blob):
        (length,) = struct.unpack(">I", blob[pos : pos + 4])
        kind = blob[pos + 4 : pos + 8]
        body = blob[pos + 8 : pos + 8 + length]
        pos += 12 + length
        try:
            if kind == b"tEXt":
                key, _, text = body.partition(b"\x00")
                out[key.decode("latin-1")] = text.decode("latin-1")
            elif kind == b"zTXt":
                key, _, rest = body.partition(b"\x00")
                out[key.decode("latin-1")] = zlib.decompress(rest[1:]).decode("latin-1")
            elif kind == b"iTXt":
                key, _, rest = body.partition(b"\x00")
                compressed, rest = rest[0], rest[2:]
                _lang, _, rest = rest.partition(b"\x00")
                _tkey, _, text = rest.partition(b"\x00")
                out[key.decode("latin-1")] = (zlib.decompress(text) if compressed else text).decode("utf-8")
        except (ValueError, zlib.error, IndexError):
            continue
        if kind == b"IEND":
            break
    return out


def card_json_from_png(blob: bytes) -> Any:
    chunks = png_text_chunks(blob)
    for key in ("ccv3", "chara"):
        if key in chunks:
            try:
                return json.loads(base64.b64decode(chunks[key]).decode("utf-8"))
            except (ValueError, UnicodeDecodeError) as e:
                raise CardError(f"the PNG's {key} chunk is not base64 JSON") from e
    raise CardError("the PNG has no character card in it (no ccv3 or chara chunk)")


def load_card(path: str | Path) -> Card:
    p = Path(path)
    blob = p.read_bytes()
    if blob.startswith(PNG_MAGIC):
        return parse_card(card_json_from_png(blob))
    try:
        return parse_card(json.loads(blob.decode("utf-8-sig")))
    except json.JSONDecodeError as e:
        raise CardError(f"{p.name} is neither a PNG card nor JSON") from e
