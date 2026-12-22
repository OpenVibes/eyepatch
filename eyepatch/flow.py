"""Hands pictures and sound from capture threads to any number of async listeners.

Pictures: every listener gets the newest one, and late ones are skipped. Sound and H.264: a short queue each, so one
slow listener never holds up the others.
"""

from __future__ import annotations

import asyncio
import threading
import time
from collections import deque
from typing import AsyncIterator, Callable

LINGER = 5.0  # seconds a camera or microphone stays on after the last listener


class Audience:
    """Counts who is watching. A capture thread waits on it, and stops when nobody has been here for a while."""

    def __init__(self) -> None:
        self.cond = threading.Condition()
        self.count, self.left = 0, 0.0
        self.changed: Callable[[], None] = lambda: None

    def __enter__(self) -> "Audience":
        with self.cond:
            self.count += 1
            self.cond.notify_all()
        self.changed()
        return self

    def __exit__(self, *_: object) -> None:
        with self.cond:
            self.count -= 1
            self.left = time.monotonic()
        self.changed()

    @property
    def wanted(self) -> bool:
        return self.count > 0 or time.monotonic() - self.left < LINGER

    def wait(self) -> None:
        with self.cond:
            self.cond.wait_for(lambda: self.count > 0)


class Latest:
    """One slot that always holds the newest picture."""

    def __init__(self) -> None:
        self.cond = threading.Condition()
        self.value: bytes | None = None
        self.seq = 0
        self._bells: set[tuple[asyncio.AbstractEventLoop, asyncio.Event]] = set()

    def put(self, value: bytes | None) -> None:
        with self.cond:
            self.value = value
            self.seq += 1
            self.cond.notify_all()
            bells = list(self._bells)
        for loop, bell in bells:
            try:
                loop.call_soon_threadsafe(bell.set)
            except RuntimeError:
                pass  # that loop is closing

    def next(self, seq: int, timeout: float = 1) -> tuple[int, bytes | None]:
        """For threads: the newest value once it's newer than `seq`."""
        with self.cond:
            self.cond.wait_for(lambda: self.value is not None and self.seq != seq, timeout)
            return (self.seq, self.value) if self.value is not None and self.seq != seq else (seq, None)

    async def follow(self) -> AsyncIterator[bytes]:
        bell = asyncio.Event()
        entry = (asyncio.get_running_loop(), bell)
        with self.cond:
            self._bells.add(entry)
        seq = -1
        try:
            while True:
                bell.clear()
                with self.cond:
                    value, now = self.value, self.seq
                if value is not None and now != seq:
                    seq = now
                    yield value
                else:
                    await bell.wait()
        finally:
            with self.cond:
                self._bells.discard(entry)


class Pipe:
    """A live stream of pieces. Each listener has a queue; when it's full the oldest goes (or, for video, everything up to
    the next key frame)."""

    def __init__(self, depth: int = 50, keyed: bool = False) -> None:
        self.lock = threading.Lock()
        self.depth, self.keyed = depth, keyed
        self.taps: list["Tap"] = []

    def put(self, piece: bytes, key: bool = True) -> None:
        with self.lock:
            taps = list(self.taps)
        for t in taps:
            t.offer(piece, key)

    def tap(self, first: list[bytes] = []) -> "Tap":
        t = Tap(self, first)
        with self.lock:
            self.taps.append(t)
        return t


class Tap:
    def __init__(self, pipe: Pipe, first: list[bytes]) -> None:
        self.pipe, self.queue = pipe, deque(first)
        self.loop, self.bell, self.lock = asyncio.get_running_loop(), asyncio.Event(), threading.Lock()
        self.skipping = pipe.keyed

    def offer(self, piece: bytes, key: bool) -> None:
        with self.lock:
            if self.pipe.keyed:
                if key:
                    self.skipping = False
                elif self.skipping:
                    return
                if len(self.queue) >= self.pipe.depth:
                    self.queue.clear()
                    self.skipping = not key
                    if not key:
                        return
            elif len(self.queue) >= self.pipe.depth:
                self.queue.popleft()
            self.queue.append(piece)
        try:
            self.loop.call_soon_threadsafe(self.bell.set)
        except RuntimeError:
            pass

    async def __aiter__(self) -> AsyncIterator[bytes]:
        try:
            while True:
                self.bell.clear()
                with self.lock:
                    got = b"".join(self.queue)
                    self.queue.clear()
                if got:
                    yield got
                else:
                    await self.bell.wait()
        finally:
            with self.pipe.lock:
                if self in self.pipe.taps:
                    self.pipe.taps.remove(self)
