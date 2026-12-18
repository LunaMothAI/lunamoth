"""The Speaker: one line at a time, interruptible.

Lines queue up; while one plays, the next is already being synthesised.
`interrupt()` drops everything queued, cancels what is playing and tells the
stage to stop, which is what makes talking over the character work.
"""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass

from ..director import Speak
from .tts import TTS

log = logging.getLogger("lunamoth.speaker")


@dataclass
class Spoken:
    line: Speak
    seconds: float
    interrupted: bool = False


class Speaker:
    def __init__(self, tts: TTS, stage, *, max_queue: int = 8):
        self.tts = tts
        self.stage = stage
        self.queue: asyncio.Queue[Speak] = asyncio.Queue(max_queue)
        self.history: list[Spoken] = []
        self.current: Speak | None = None
        self._play: asyncio.Task | None = None
        self._worker: asyncio.Task | None = None
        self.generation = 0  # bumped by interrupt; stale syntheses are dropped

    def start(self) -> None:
        if self._worker is None or self._worker.done():
            self._worker = asyncio.get_running_loop().create_task(self._run(), name="lunamoth-speaker")

    async def stop(self) -> None:
        if self._worker:
            self._worker.cancel()
            await asyncio.gather(self._worker, return_exceptions=True)
            self._worker = None

    def say(self, line: Speak) -> bool:
        """Queue a line. False when the queue is full (the line is dropped)."""
        self.start()
        try:
            self.queue.put_nowait(line)
            return True
        except asyncio.QueueFull:
            log.warning("speech queue full, dropped: %s", line.text[:40])
            return False

    async def interrupt(self, reason: str = "") -> None:
        self.generation += 1
        while not self.queue.empty():
            self.queue.get_nowait()
        if self._play and not self._play.done():
            self._play.cancel()
        await self.stage.interrupt()

    @property
    def busy(self) -> bool:
        return self.current is not None or not self.queue.empty()

    async def idle(self, timeout: float = 10) -> None:
        """Tests: wait until nothing is queued or playing."""
        async with asyncio.timeout(timeout):
            while self.busy:
                await asyncio.sleep(0.01)

    async def _run(self) -> None:
        pending: asyncio.Task | None = None
        pending_line: Speak | None = None
        pending_gen = -1
        while True:
            if pending is None:
                pending_line = await self.queue.get()
                pending_gen = self.generation
                pending = asyncio.ensure_future(self.tts.synthesize(pending_line.text, emotion=pending_line.emotion))
            line, gen, synth = pending_line, pending_gen, pending
            pending = None
            self.current = line
            try:
                clip = await synth
            except Exception as e:
                log.warning("TTS failed for %r: %s", line.text[:40], e)
                self.current = None
                continue
            if gen != self.generation:  # interrupted while synthesising
                self.current = None
                continue
            # Start the next synthesis while this one plays.
            if not self.queue.empty():
                pending_line = self.queue.get_nowait()
                pending_gen = self.generation
                pending = asyncio.ensure_future(self.tts.synthesize(pending_line.text, emotion=pending_line.emotion))
            self._play = asyncio.ensure_future(self.stage.play(line, clip))
            spoken = Spoken(line, clip.seconds)
            try:
                await self._play
            except asyncio.CancelledError:
                if self._worker and self._worker.cancelling():
                    raise
                spoken.interrupted = True
            finally:
                self.history.append(spoken)
                self.current = None
                self._play = None
            if pending is not None and pending_gen != self.generation:
                pending.cancel()
                pending = None
