"""Microphones (and what the computer itself plays) through PulseAudio or PipeWire, and RNNoise to clean them.
Everything is 16-bit little-endian, 48 kHz, mono."""

from __future__ import annotations

import ctypes
import errno
import hashlib
import json
import math
import os
import select
import shutil
import subprocess
import threading
import time
from pathlib import Path
from typing import Any

import numpy as np

from .flow import Audience, Pipe

RATE = 48000
CHUNK = RATE * 2 // 50  # 20 ms


def _library() -> ctypes.CDLL | None:
    for name in ("librnnoise.so", "librnnoise.dylib"):
        path = Path(__file__).with_name("lib") / name
        if path.exists():
            try:
                lib = ctypes.CDLL(str(path))
            except OSError:
                continue
            lib.rnnoise_create.restype = ctypes.c_void_p
            lib.rnnoise_create.argtypes = [ctypes.c_void_p]
            lib.rnnoise_destroy.argtypes = [ctypes.c_void_p]
            lib.rnnoise_process_frame.restype = ctypes.c_float
            lib.rnnoise_process_frame.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float), ctypes.POINTER(ctypes.c_float)]
            return lib
    return None


RNNOISE = _library()
FILTERS = ["rnnoise"] if RNNOISE else []


class Cleaner:
    """RNNoise on one stream: takes any number of samples, gives back as many whole 10 ms frames as it can."""

    FRAME = 480

    def __init__(self) -> None:
        assert RNNOISE
        self.state = RNNOISE.rnnoise_create(None)
        self.rest = np.zeros(0, np.float32)
        self.out = np.zeros(self.FRAME, np.float32)

    def __call__(self, pcm: bytes) -> bytes:
        data = np.concatenate([self.rest, np.frombuffer(pcm, "<i2").astype(np.float32)])
        whole = len(data) // self.FRAME
        self.rest = data[whole * self.FRAME :].copy()
        done = np.empty(whole * self.FRAME, np.float32)
        ptr = ctypes.POINTER(ctypes.c_float)
        for i in range(whole):
            piece = data[i * self.FRAME : (i + 1) * self.FRAME].copy()
            RNNOISE.rnnoise_process_frame(self.state, self.out.ctypes.data_as(ptr), piece.ctypes.data_as(ptr))
            done[i * self.FRAME : (i + 1) * self.FRAME] = self.out
        return np.clip(done, -32768, 32767).astype("<i2").tobytes()

    def close(self) -> None:
        if self.state:
            RNNOISE.rnnoise_destroy(self.state)
            self.state = None


class Ear:
    kind = "mic"

    def __init__(self, ident: str, name: str, eye: str | None = None):
        self.id, self.name, self.eye = ident, name, eye
        self.audience, self.sound = Audience(), Pipe(depth=50)
        self.state, self.message = "off", ""
        self.power, self.last = -90.0, 0.0
        self.changed = lambda: None
        self.audience.changed = lambda: self.changed()

    def arrived(self, pcm: bytes) -> None:
        if self.state != "live":
            self.to("live")
        x = np.frombuffer(pcm, "<i2").astype(np.float32)
        db = 10 * math.log10(max(float(np.mean(x * x)) / 32768**2, 1e-9)) if len(x) else -90
        self.power, self.last = max(db, self.power - 2), time.monotonic()
        self.sound.put(pcm)

    def to(self, state: str, message: str = "") -> None:
        if (state, message) != (self.state, self.message):
            self.state, self.message = state, message
            self.changed()

    @property
    def online(self) -> bool:
        return self.state != "unplugged"

    def out(self) -> dict[str, Any]:
        live = self.state == "live" and time.monotonic() - self.last < 1
        return {"id": self.id, "name": self.name, "kind": self.kind, "state": self.state, "message": self.message, "online": self.online,
                "listeners": self.audience.count, "level": round(self.power, 1) if live else None, "eye": self.eye, "filters": FILTERS}


def find() -> list[dict[str, str]] | None:
    """What the sound server can record from, or None when it isn't reachable."""
    if not shutil.which("pactl"):
        return None
    try:
        got = subprocess.run(["pactl", "-f", "json", "list", "sources"], capture_output=True, timeout=4, check=True, env=os.environ | {"LC_ALL": "C"})
        found = json.loads(got.stdout)
    except (OSError, subprocess.SubprocessError, ValueError):
        return None
    out = []
    for s in found:
        props = s.get("properties", {})
        monitor = props.get("device.class") == "monitor" or s["name"].endswith(".monitor")
        if monitor and "hdmi" in s["name"].lower():
            continue  # nobody means the sound of a screen that isn't there
        name = props.get("device.profile.description") or s.get("description") or s["name"]
        card = props.get("alsa.card_name") or props.get("device.product.name") or ""
        if not monitor and card and props.get("device.bus") == "usb":
            name = card
        out.append({"id": "ear-" + hashlib.sha256(s["name"].encode()).hexdigest()[:8], "source": s["name"],
                    "name": "What this computer plays" if monitor else name, "kind": "playback" if monitor else "mic"})
    return out


class PulseEar(Ear):
    """A microphone that's open only while someone listens."""

    def __init__(self, found: dict[str, str]):
        super().__init__(found["id"], found["name"])
        self.kind, self.source, self.gone = found["kind"], found["source"], False
        threading.Thread(target=self._run, daemon=True, name=self.id).start()

    def _run(self) -> None:
        while not self.gone:
            self.audience.wait()
            try:
                self._capture()
                self.to("off")
            except Exception as e:  # noqa: BLE001
                self.to("error", getattr(e, "strerror", None) or str(e))
                time.sleep(2)

    def _capture(self) -> None:
        self.to("starting")
        p = subprocess.Popen(["parec", "--raw", "--format=s16le", f"--rate={RATE}", "--channels=1", "--latency-msec=20",
                              "--client-name=eyepatch", f"--device={self.source}"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            out, pending = p.stdout.fileno(), b""  # type: ignore[union-attr]
            while self.audience.wanted and not self.gone:
                if not select.select([out], [], [], 3)[0]:
                    raise OSError(errno.ETIMEDOUT, "The microphone stopped sending sound")
                data = os.read(out, 16384)
                if not data:
                    err = p.stderr.read().decode(errors="replace").strip().splitlines()  # type: ignore[union-attr]
                    raise OSError(errno.EIO, err[-1] if err else "The sound server isn't reachable")
                pending += data
                cut = len(pending) - len(pending) % CHUNK
                if cut:
                    self.arrived(pending[:cut])
                    pending = pending[cut:]
        finally:
            p.terminate()
            try:
                p.wait(2)
            except subprocess.TimeoutExpired:
                p.kill()
