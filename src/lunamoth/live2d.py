"""Live2D models for the pet: a short catalog of Live2D's free sample models,
downloaded on demand, plus models you import yourself.

Everything lives under LUNAMOTH_HOME (the pet sets it to <checkout>/.lunamoth):

    live2d/live2dcubismcore.min.js     Live2D Cubism Core, from Live2D's own site
    live2d-models/<id>/                one folder per model, with lunamoth.json

Nothing here is bundled in the repository: the sample models are under Live2D's
Free Material License and the Core under the Live2D Proprietary Software
License, so each machine fetches them from Live2D directly (pinned to one commit
of Live2D/CubismWebSamples).

    lunamoth live2d list
    lunamoth live2d download hiyori
    lunamoth live2d import ~/Downloads/MyModel
    lunamoth live2d remove natori
"""

from __future__ import annotations

import json
import os
import re
import shutil
import sys
import tempfile
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path, PurePosixPath

import httpx

SAMPLES_COMMIT = "b1de66b0b1f1cb881d95fb6158622aeb6a2827bd"
SAMPLES_URL = f"https://raw.githubusercontent.com/Live2D/CubismWebSamples/{SAMPLES_COMMIT}/Samples/Resources"
CORE_URL = "https://cubism.live2d.com/sdk-web/cubismcore/live2dcubismcore.min.js"
LICENSE_URL = "https://www.live2d.com/eula/live2d-free-material-license-agreement_en.html"
DEFAULT = "hiyori"
META = "lunamoth.json"

# The emotions the Director uses -> each model's expression index (Expressions order in model3.json).
_MAO = {"neutral": 0, "anger": 2, "disgust": 2, "fear": 1, "joy": 3, "smirk": 3, "sadness": 1, "surprise": 3}
_NATORI = {"neutral": 2, "anger": 0, "disgust": 0, "fear": 3, "joy": 4, "smirk": 1, "sadness": 3, "surprise": 5}


@dataclass(frozen=True)
class Sample:
    id: str
    source: str  # folder name in CubismWebSamples
    title: str
    title_zh: str
    note: str
    note_zh: str
    mb: float
    emotion_map: dict[str, int] = field(default_factory=dict)


CATALOG: tuple[Sample, ...] = (
    Sample(
        "hiyori",
        "Hiyori",
        "Hiyori Momose",
        "桃濑日和",
        "The free model Neuro-sama started with",
        "Neuro-sama 早期用的免费模型",
        4.9,
    ),
    Sample("haru", "Haru", "Haru", "春", "Office lady, many motions", "职场女性，动作多", 4.3),
    Sample("mao", "Mao", "Mao", "真绪", "Witch with a paintbrush", "拿画笔的小魔女", 4.3, _MAO),
    Sample("natori", "Natori", "Natori", "名取", "Young man with expressive faces", "表情丰富的男生", 3.5, _NATORI),
    Sample("rice", "Rice", "Rice", "莱斯", "Mage girl", "魔法少女", 3.2),
    Sample("ren", "Ren", "Ren", "莲", "Boy in a hoodie", "穿连帽衫的男生", 2.5),
    Sample("mark", "Mark", "Mark", "马克", "Simple, light", "简洁轻量", 0.7),
    Sample("wanko", "Wanko", "Wanko", "小狗", "A dog in a bowl", "碗里的小狗", 0.8),
)
BY_ID = {s.id: s for s in CATALOG}


def home() -> Path:
    env = os.environ.get("LUNAMOTH_HOME", "").strip()
    if env:
        return Path(env).expanduser()
    if sys.platform == "darwin":
        return Path.home() / "Library" / "Application Support" / "LunaMoth"
    return Path.home() / ".lunamoth"


def models_dir(base: Path | None = None) -> Path:
    return (base or home()) / "live2d-models"


def core_path(base: Path | None = None) -> Path:
    return (base or home()) / "live2d" / "live2dcubismcore.min.js"


def _model3(folder: Path) -> Path | None:
    found = sorted(folder.glob("*.model3.json")) or sorted(folder.rglob("*.model3.json"))
    return found[0] if found else None


def _meta(folder: Path) -> dict:
    try:
        meta = json.loads((folder / META).read_text(encoding="utf-8"))
        return meta if isinstance(meta, dict) else {}
    except (OSError, ValueError):
        return {}


def installed(base: Path | None = None) -> dict[str, Path]:
    """id -> the model's .model3.json, for every model on this machine."""
    root = models_dir(base)
    out: dict[str, Path] = {}
    if root.is_dir():
        for folder in sorted(p for p in root.iterdir() if p.is_dir() and not p.name.startswith(".")):
            m = _model3(folder)
            if m:
                out[folder.name] = m
    return out


def listing(base: Path | None = None) -> list[dict]:
    """The catalog and imported models, for the Settings window."""
    have = installed(base)
    rows = [
        {
            "id": s.id,
            "title": s.title,
            "title_zh": s.title_zh,
            "note": s.note,
            "note_zh": s.note_zh,
            "mb": s.mb,
            "sample": True,
            "installed": s.id in have,
            "default": s.id == DEFAULT,
        }
        for s in CATALOG
    ]
    for mid, path in have.items():
        if mid in BY_ID:
            continue
        meta = _meta(path.parent if path.parent.parent == models_dir(base) else models_dir(base) / mid)
        title = meta.get("title") or mid
        rows.append(
            {
                "id": mid,
                "title": title,
                "title_zh": title,
                "note": "Imported",
                "note_zh": "导入的模型",
                "mb": round(sum(f.stat().st_size for f in (models_dir(base) / mid).rglob("*") if f.is_file()) / 1e6, 1),
                "sample": False,
                "installed": True,
                "default": False,
            }
        )
    return rows


def model_info(name: str, base: Path | None = None) -> dict | None:
    """What the pet page needs to load an installed model, or None."""
    path = installed(base).get(name)
    if path is None:
        return None
    rel = path.relative_to(models_dir(base)).as_posix()
    meta = _meta(models_dir(base) / name)
    emotion = meta.get("emotion_map") or (BY_ID[name].emotion_map if name in BY_ID else {})
    return {"name": name, "url": f"/models/{rel}", "emotionMap": dict(emotion), "kScale": meta.get("kScale", 1.0)}


# -- fetching ----------------------------------------------------------------------


def _safe(rel: str) -> str:
    """A path from a model3.json, kept inside the model folder."""
    p = PurePosixPath(rel.replace("\\", "/"))
    if p.is_absolute() or ".." in p.parts or not p.parts:
        raise ValueError(f"unsafe path in model3.json: {rel!r}")
    return p.as_posix()


def referenced_files(model3: dict) -> list[str]:
    refs = model3.get("FileReferences") or {}
    files: list[str] = []
    for key in ("Moc", "Physics", "Pose", "DisplayInfo", "UserData"):
        if isinstance(refs.get(key), str):
            files.append(refs[key])
    files += [t for t in refs.get("Textures") or [] if isinstance(t, str)]
    files += [
        e["File"] for e in refs.get("Expressions") or [] if isinstance(e, dict) and isinstance(e.get("File"), str)
    ]
    for group in (refs.get("Motions") or {}).values():
        for m in group if isinstance(group, list) else []:
            if isinstance(m, dict):
                files += [m[k] for k in ("File", "Sound") if isinstance(m.get(k), str)]
    seen: list[str] = []
    for f in map(_safe, files):
        if f not in seen:
            seen.append(f)
    return seen


Progress = Callable[[str, int, int], None]


def _client() -> httpx.Client:
    return httpx.Client(follow_redirects=True, timeout=httpx.Timeout(30.0, connect=10.0))


def ensure_core(base: Path | None = None, client: httpx.Client | None = None) -> Path:
    dest = core_path(base)
    if dest.is_file() and dest.stat().st_size > 10_000:
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    c = client or _client()
    try:
        r = c.get(CORE_URL)
        r.raise_for_status()
        if b"Live2DCubismCore" not in r.content[:20000]:
            raise RuntimeError("the Live2D Cubism Core download does not look right")
        tmp = dest.with_suffix(".part")
        tmp.write_bytes(r.content)
        tmp.replace(dest)
    finally:
        if client is None:
            c.close()
    return dest


def download(
    model_id: str, base: Path | None = None, progress: Progress | None = None, client: httpx.Client | None = None
) -> Path:
    """Fetch a catalog model (and the Core if missing) into live2d-models/<id>/."""
    sample = BY_ID.get(model_id)
    if sample is None:
        raise KeyError(f"no sample model {model_id!r}; choose from {', '.join(BY_ID)}")
    base = base or home()
    dest = models_dir(base) / sample.id
    own = client is None
    c = client or _client()
    try:
        ensure_core(base, c)
        url = f"{SAMPLES_URL}/{sample.source}"
        r = c.get(f"{url}/{sample.source}.model3.json")
        r.raise_for_status()
        model3 = r.json()
        files = referenced_files(model3)
        models_dir(base).mkdir(parents=True, exist_ok=True)
        tmp = Path(tempfile.mkdtemp(prefix=f".{sample.id}-", dir=models_dir(base)))
        try:
            (tmp / f"{sample.source}.model3.json").write_bytes(r.content)
            for i, rel in enumerate(files, 1):
                if progress:
                    progress(sample.id, i, len(files))
                fr = c.get(f"{url}/{rel}")
                fr.raise_for_status()
                out = tmp / rel
                out.parent.mkdir(parents=True, exist_ok=True)
                out.write_bytes(fr.content)
            meta = {
                "title": sample.title,
                "source": f"Live2D/CubismWebSamples@{SAMPLES_COMMIT[:7]}/{sample.source}",
                "license": LICENSE_URL,
                "emotion_map": sample.emotion_map,
            }
            (tmp / META).write_text(json.dumps(meta, ensure_ascii=False, indent=2), encoding="utf-8")
            if dest.exists():
                shutil.rmtree(dest)
            tmp.replace(dest)
        except BaseException:
            shutil.rmtree(tmp, ignore_errors=True)
            raise
    finally:
        if own:
            c.close()
    return dest / f"{sample.source}.model3.json"


_SLUG = re.compile(r"[^A-Za-z0-9_-]+")


def import_model(src: Path, name: str | None = None, base: Path | None = None) -> str:
    """Copy a model folder (one with a .model3.json in it) into live2d-models/. Returns its id."""
    src = Path(src).expanduser()
    if src.is_file() and src.name.endswith(".model3.json"):
        src = src.parent
    model3 = _model3(src) if src.is_dir() else None
    if model3 is None:
        raise ValueError(f"no .model3.json in {src}")
    folder = model3.parent
    referenced_files(json.loads(model3.read_text(encoding="utf-8")))  # refuses unsafe paths
    mid = _SLUG.sub("-", (name or src.name)).strip("-").lower() or "model"
    if mid in BY_ID:
        mid += "-imported"
    dest = models_dir(base) / mid
    if dest.exists():
        raise FileExistsError(f"a model named {mid!r} is already installed")
    shutil.copytree(folder, dest, ignore=shutil.ignore_patterns(".*"))
    meta = {"title": name or src.name, "source": str(src), "imported": True}
    (dest / META).write_text(json.dumps(meta, ensure_ascii=False, indent=2), encoding="utf-8")
    return mid


def remove(model_id: str, base: Path | None = None) -> None:
    dest = models_dir(base) / model_id
    if not dest.is_dir() or dest.parent != models_dir(base):
        raise KeyError(f"{model_id!r} is not installed")
    shutil.rmtree(dest)
