"""Made-up cameras for trying Eyepatch without one: sitters from the Met's open collection, breathing a little."""

from __future__ import annotations

import io
import math
import threading
import time
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image

from .sound import CHUNK, RATE, Ear
from .v4l import Eye

CAST = Path(__file__).with_name("cast")
FPS, LOOP = 20, 100


class DemoEye(Eye):
    kind = "demo"

    def __init__(self, ident: str, name: str, sitter: str, seed: float):
        super().__init__(ident, name)
        self.path, self.seed = CAST / f"{sitter}.jpg", seed
        self.qualities, self.quality = ["1080p", "720p", "480p"], "720p"
        self.frames: list[bytes] = []
        self.focus = {"auto": True, "value": 240, "min": 0, "max": 1023, "finding": False}
        self._controls = [
            {"id": 1, "name": "Brightness", "kind": "int", "min": -64, "max": 64, "step": 1, "default": 0, "value": 0, "inactive": False, "menu": []},
            {"id": 2, "name": "Contrast", "kind": "int", "min": 0, "max": 95, "step": 1, "default": 32, "value": 32, "inactive": False, "menu": []},
            {"id": 3, "name": "Auto white balance", "kind": "bool", "min": 0, "max": 1, "step": 1, "default": 1, "value": 1, "inactive": False, "menu": []},
            {"id": 4, "name": "Power line frequency", "kind": "menu", "min": 0, "max": 2, "step": 1, "default": 1, "value": 1, "inactive": False,
             "menu": [{"value": 0, "name": "Off"}, {"value": 1, "name": "50 Hz"}, {"value": 2, "name": "60 Hz"}]},
        ]
        im = Image.open(self.path)
        im.thumbnail((320, 320))
        out = io.BytesIO()
        im.save(out, "JPEG", quality=76)
        self.thumb = out.getvalue()
        threading.Thread(target=self._run, daemon=True).start()

    def out(self) -> dict[str, Any]:
        return super().out() | {"kind": "usb", "controls": True}  # the apps show it like a real one

    def _frame(self, src: Image.Image, i: int) -> bytes:
        t = 2 * math.pi * i / LOOP
        dx, dy = 9 * math.sin(t + self.seed), 5 * math.sin(2 * t + self.seed)
        z = 1.045 + 0.008 * math.sin(2 * t)
        a = math.radians(0.7 * math.sin(t + self.seed * 2))
        w, h = src.size
        ca, sa = math.cos(a) / z, math.sin(a) / z
        cx, cy = w / 2 + dx, h / 2 + dy
        im = src.transform((1280, 720), Image.Transform.AFFINE, (ca * w / 1280, sa * h / 720, cx - ca * w / 2 - sa * h / 2, -sa * w / 1280,
                           ca * h / 720, cy + sa * w / 2 - ca * h / 2), Image.Resampling.BILINEAR)
        out = io.BytesIO()
        im.save(out, "JPEG", quality=88)
        return out.getvalue()

    def _run(self) -> None:
        src = None
        i = 0
        while True:
            self.audience.wait()
            src = src or Image.open(self.path).convert("RGB")
            due = time.monotonic()
            while self.audience.wanted:
                if len(self.frames) < LOOP:
                    self.frames.append(self._frame(src, len(self.frames)))
                    i = len(self.frames) - 1
                self.arrived(self.frames[i % len(self.frames)], (1280, 720))
                i += 1
                due = max(due + 1 / FPS, time.monotonic() - 0.2)
                time.sleep(max(0, due - time.monotonic()))
            thumb = self.thumb
            self.to("off")
            self.thumb = thumb

    def controls(self) -> list[dict[str, Any]]:
        return self._controls

    def set_control(self, ident: int, value: int) -> None:
        for c in self._controls:
            if c["id"] == ident:
                c["value"] = min(max(value, c["min"]), c["max"])

    def reset_controls(self) -> None:
        for c in self._controls:
            c["value"] = c["default"]

    def set_focus(self, auto: bool, value: int | None = None) -> None:
        self.focus |= {"auto": auto} | ({} if auto or value is None else {"value": value})  # type: ignore[operator]
        self.changed()

    def find_focus(self) -> None:
        def sweep() -> None:
            self.focus["finding"] = True  # type: ignore[index]
            self.changed()
            time.sleep(4)
            self.focus |= {"finding": False, "auto": False, "value": 312}  # type: ignore[operator]
            self.changed()

        threading.Thread(target=sweep, daemon=True).start()


class DemoPhone(DemoEye):
    kind = "phone"

    def __init__(self, ident: str, name: str, sitter: str, seed: float):
        super().__init__(ident, name, sitter, seed)
        self.focus = None
        self.info = {"model": "Pocket phone", "lens": "back", "zoom": 1.0, "torch": False, "has_torch": True, "rotation": 0, "battery": 78,
                     "charging": False, "lenses": [
                         {"id": "wide", "label": "Ultra-wide", "facing": "back", "min_zoom": 0.6, "max_zoom": 1},
                         {"id": "back", "label": "Main", "facing": "back", "min_zoom": 1, "max_zoom": 10},
                         {"id": "front", "label": "Selfie", "facing": "front", "min_zoom": 1, "max_zoom": 4}]}

    def out(self) -> dict[str, Any]:
        return super().out() | {"kind": "phone", "controls": False, "phone": self.info}

    def drive(self, lens: str | None, zoom: float | None, torch: bool | None) -> None:
        self.info |= {k: v for k, v in (("lens", lens), ("zoom", zoom), ("torch", torch)) if v is not None}
        self.changed()


class DemoEar(Ear):
    """Something with the rhythm of speech over a fan's hiss, so the meters move and the noise filter has work."""

    def __init__(self, ident: str, name: str, eye: str | None, pitch: float):
        super().__init__(ident, name, eye)
        self.pitch = pitch
        threading.Thread(target=self._run, daemon=True).start()

    def _run(self) -> None:
        rng, n, phase = np.random.default_rng(7), CHUNK // 2, 0.0
        while True:
            self.audience.wait()
            due, k = time.monotonic(), 0
            while self.audience.wanted:
                t = (np.arange(n) + k * n) / RATE
                say = np.clip(np.sin(2 * np.pi * 2.6 * t) * 1.4, 0, 1) * (np.sin(2 * np.pi * 0.23 * t) > -0.35)
                f = self.pitch * (1 + 0.12 * np.sin(2 * np.pi * 0.7 * t))
                ph = phase + 2 * np.pi * np.cumsum(f) / RATE
                phase = float(ph[-1] % (2 * np.pi))
                voice = sum(np.sin(ph * h) / h**1.3 for h in range(1, 9)) * say * 0.14
                x = voice + rng.normal(0, 0.009, n)
                self.arrived((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())
                k += 1
                due = max(due + n / RATE, time.monotonic() - 0.2)
                time.sleep(max(0, due - time.monotonic()))
            self.to("off")


def cast() -> list[tuple[Eye, Ear | None]]:
    desk = DemoEye("cam-desk", "Desk camera", "youngman", 0.0)
    window = DemoEye("cam-window", "Window camera", "pitcher", 1.7)
    shelf = DemoEye("cam-shelf", "Shelf camera", "hals", 3.1)
    phone = DemoPhone("phone-pocket", "Pocket phone", "pink", 4.4)
    return [(desk, DemoEar("ear-desk", "Desk microphone", None, 118)), (window, DemoEar("ear-headset", "Headset", None, 190)),
            (shelf, None), (phone, DemoEar("ear-phone-pocket", "Pocket phone", "phone-pocket", 205))]


