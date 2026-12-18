"""Emotions: inline tags like [joy] in a line, a small keyword fallback, and
mapping names to the Live2D model's expression indices."""

from __future__ import annotations

import re

# The names Open-LLM-VTuber's model_dict emotionMap uses, plus "thinking".
EMOTIONS = ("neutral", "joy", "sadness", "anger", "fear", "surprise", "disgust", "smirk", "thinking")

TAG = re.compile(r"\[(" + "|".join(EMOTIONS) + r")\]", re.IGNORECASE)

# Last resort when a line carries no tag. Kept tiny on purpose: a persona
# styler (an LLM, later) should tag lines; this only stops a blank face.
KEYWORDS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("sadness", re.compile(r"抱歉|对不起|失败|出错|问题|sorry|failed|error|can't|cannot", re.IGNORECASE)),
    ("surprise", re.compile(r"咦|诶|哇|wow|whoa|oh!", re.IGNORECASE)),
    ("joy", re.compile(r"好了|搞定|完成|成功|太好|done|finished|great|nice", re.IGNORECASE)),
)

# When the model has no expression for an emotion, try these in order.
FALLBACK = {"thinking": ("neutral",), "smirk": ("joy",), "disgust": ("anger",), "fear": ("sadness",)}


def split_tags(text: str) -> tuple[str, list[str]]:
    """('[joy] 好了', ...) -> ('好了', ['joy'])"""
    tags = [m.group(1).lower() for m in TAG.finditer(text)]
    clean = re.sub(r"\s{2,}", " ", TAG.sub("", text)).strip()
    return clean, tags


def guess(text: str) -> str:
    for name, pattern in KEYWORDS:
        if pattern.search(text):
            return name
    return "neutral"


def expression_index(emotion: str | None, emotion_map: dict[str, int]) -> int | None:
    if not emotion:
        return None
    for name in (emotion, *FALLBACK.get(emotion, ())):
        if name in emotion_map:
            return emotion_map[name]
    return None
