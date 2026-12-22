"""Everything the hub offers right now: the computer's cameras and microphones, phones, and the Mac apps that can be
worked from afar."""

from __future__ import annotations

import asyncio
import os
import threading
import time
from pathlib import Path
from typing import Any, Callable

from . import __version__, sound, v4l
from .config import Config
from .phones import PhoneEye, phone_id
from .sound import Ear, PulseEar
from .store import Problem, Store
from .v4l import Eye, UsbCamera

ACTIONS = ("scene", "hide", "mute", "record", "snapshot", "react", "eye", "ear")


class Studio:
    """A Mac app that lets itself be worked from the web app, a phone or an agent."""

    def __init__(self, ident: str, name: str, send: Callable[[dict[str, Any]], None]):
        self.id, self.name, self.send = ident, name, send
        self.state: dict[str, Any] = {}

    def out(self) -> dict[str, Any]:
        return {"id": self.id, "name": self.name, "state": self.state, "online": True}


class Hub:
    def __init__(self, config: Config, store: Store):
        self.config, self.store = config, store
        self.eyes: dict[str, Eye] = {}
        self.ears: dict[str, Ear] = {}
        self.studios: dict[str, Studio] = {}
        self.version = 0
        self.listeners: set[asyncio.Event] = set()
        self.loop: asyncio.AbstractEventLoop | None = None
        self.stopping = threading.Event()
        self.sound_ok = False
        self.began = time.monotonic()
        if config.demo:
            from .demo import cast

            for eye, ear in cast():
                self.add_eye(eye)
                if ear:
                    self.add_ear(ear)
            self.sound_ok = True
        else:
            threading.Thread(target=self._look_around, daemon=True, name="sources").start()

    # --- what's there ---

    def add_eye(self, eye: Eye) -> None:
        eye.changed = self.changed
        self.eyes[eye.id] = eye
        self.changed()

    def add_ear(self, ear: Ear) -> None:
        ear.changed = self.changed
        self.ears[ear.id] = ear
        self.changed()

    def _look_around(self) -> None:
        """Notices cameras and microphones as they are plugged in or pulled out."""
        while not self.stopping.is_set():
            try:
                self._cameras()
                self._microphones()
            except Exception as e:  # noqa: BLE001
                print(f"looking for cameras: {e}", flush=True)
            self.stopping.wait(4)

    def _cameras(self) -> None:
        busy = {e.path for e in self.eyes.values() if isinstance(e, UsbCamera) and (e.dev or e.audience.wanted)}
        found = {f["id"]: f for f in v4l.find(self.config.cameras)}
        for ident, f in found.items():
            have = self.eyes.get(ident)
            if not have:
                self.add_eye(UsbCamera(f))
                print(f"camera: {f['name']} ({ident}), {', '.join(f['qualities'])}", flush=True)
            elif have.state == "unplugged":
                have.to("off")
        for eye in list(self.eyes.values()):
            if isinstance(eye, UsbCamera) and eye.id not in found and eye.path not in busy and not os.path.exists(eye.path):
                eye.to("unplugged", "The camera isn't plugged in")

    def _microphones(self) -> None:
        if self.config.sound == "off":
            return
        found = sound.find()
        self.sound_ok = found is not None
        for f in found or []:
            if f["id"] not in self.ears:
                self.add_ear(PulseEar(f))
                print(f"sound: {f['name']} ({f['id']})", flush=True)
            elif self.ears[f["id"]].state == "unplugged":
                self.ears[f["id"]].to("off")
        if found is not None:
            here = {f["id"] for f in found}
            for ear in list(self.ears.values()):
                if isinstance(ear, PulseEar) and ear.id not in here:
                    ear.to("unplugged", "The microphone isn't plugged in")

    def sound_missing(self) -> bool:
        """The sound server's folder was mounted before it had a socket (right after a reboot). Only a restart of the
        container sees the new one, so the server ends itself, a few times at most, while nobody is watching."""
        server = os.environ.get("PULSE_SERVER", "")
        if self.config.demo or self.config.sound == "off" or not server.startswith("unix:") or Path(server[5:]).exists():
            return False
        quiet = not any(e.audience.wanted for e in self.eyes.values()) and not any(e.socket for e in self.eyes.values() if isinstance(e, PhoneEye))
        return quiet and time.monotonic() - self.began > 60

    def eye(self, ident: str) -> Eye:
        if ident not in self.eyes:
            raise Problem(404, "There is no such camera.")
        return self.eyes[ident]

    def ear(self, ident: str) -> Ear:
        if ident not in self.ears:
            raise Problem(404, "There is no such microphone.")
        return self.ears[ident]

    def phone(self, hello: dict[str, Any]) -> PhoneEye:
        ident = phone_id(str(hello.get("uid") or hello.get("name") or "phone"))
        name = str(hello.get("name") or "Phone")[:60]
        eye = self.eyes.get(ident)
        if not isinstance(eye, PhoneEye):
            eye = PhoneEye(ident, name, str(hello.get("model", "")))
            self.add_eye(eye)
            self.add_ear(eye.ear)

            def changed() -> None:  # someone came or went: the phone may have to start or stop filming
                eye.ask()
                self.changed()

            eye.audience.changed = eye.ear.audience.changed = changed
        eye.name = eye.ear.name = name
        return eye

    def forget(self, ident: str) -> None:
        eye = self.eye(ident)
        if not isinstance(eye, PhoneEye) or eye.socket:
            raise Problem(409, "Only a phone that isn't connected can be taken off the list.")
        self.eyes.pop(ident, None)
        self.ears.pop(eye.ear.id, None)
        self.changed()

    def out(self) -> dict[str, Any]:
        named = self.store.named()

        def dress(items: Any) -> list[dict[str, Any]]:
            rows = []
            for s in list(items):
                mine = named.get(s.id, {})
                rows.append(s.out() | {"hidden": bool(mine.get("hidden"))} | ({"name": mine["name"]} if mine.get("name") else {}))
            return sorted(rows, key=lambda r: (not r["online"], r["kind"] == "playback", r["kind"] == "phone"))

        return {"hub": {"name": self.config.name, "version": __version__}, "eyes": dress(self.eyes.values()),
                "ears": dress(self.ears.values()), "studios": [s.out() for s in list(self.studios.values())]}

    # --- news ---

    def changed(self) -> None:
        self.version += 1
        if self.loop:
            try:
                self.loop.call_soon_threadsafe(self._ring)
            except RuntimeError:
                pass

    def _ring(self) -> None:
        for bell in self.listeners:
            bell.set()

    # --- the Mac apps ---

    def do(self, ident: str, action: str, value: Any = None) -> None:
        studio = self.studios.get(ident) or (next(iter(self.studios.values())) if ident in ("", "any") and self.studios else None)
        if not studio:
            raise Problem(404, "That Mac isn't connected. Open Eyepatch on it.")
        if action not in ACTIONS:
            raise Problem(400, f"A Mac can do: {', '.join(ACTIONS)}.")
        studio.send({"type": "do", "action": action} | ({} if value is None else {"value": value}))
