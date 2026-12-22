"""A phone as a camera and a microphone. The phone keeps one socket open and only films while someone watches."""

from __future__ import annotations

import asyncio
import hashlib
import io
import json
import struct
import threading
import time
from collections import deque
from typing import Any

from .flow import Audience, Pipe
from .sound import Ear
from .store import Problem
from .v4l import Eye

HEIGHTS = {"1080p": (1080, 8_000_000), "720p": (720, 4_000_000), "480p": (480, 1_800_000)}
CONFIG, KEY, DELTA, SOUND = 1, 2, 3, 4


def record(kind: int, turns: int, pts: int, data: bytes) -> bytes:
    flags = {CONFIG: 1, KEY: 2}.get(kind, 0)
    return struct.pack(">IBBHQ", len(data) + 12, flags, turns, 0, pts) + data


class PhoneEar(Ear):
    kind = "phone"


class PhoneEye(Eye):
    kind = "phone"
    h264 = True

    def __init__(self, ident: str, name: str, model: str):
        super().__init__(ident, name)
        self.qualities, self.quality = list(HEIGHTS), "1080p"
        self.info: dict[str, Any] = {"model": model, "lenses": [], "lens": None, "zoom": 1.0, "torch": False, "has_torch": False,
                                     "rotation": 0, "battery": None, "charging": False}
        self.video = Pipe(depth=90, keyed=True)
        self.jpegs = Audience()  # those who need JPEG: browsers, agents, thumbnails
        self.jpegs.changed = lambda: self.audience.changed()
        self.ear = PhoneEar(ident.replace("phone-", "ear-phone-"), name, ident)
        self.socket: Any = None
        self.outbox: asyncio.Queue[dict[str, Any]] | None = None
        self.loop: asyncio.AbstractEventLoop | None = None
        self.config = b""
        self.wants: dict[str, Any] = {}
        self.decode_queue: deque[tuple[int, int, bytes]] = deque()
        self.decode_bell = threading.Condition()
        self.decoding = False
        self.state, self.message = "unplugged", "The phone isn't connected"
        self.ear.state, self.ear.message = self.state, self.message

    # --- what the phone is asked for ---

    def tell(self, message: dict[str, Any]) -> None:
        if self.loop and self.outbox:
            self.loop.call_soon_threadsafe(self.outbox.put_nowait, message)

    def ask(self) -> None:
        """Tells the phone what's needed now, if that changed."""
        height, bitrate = HEIGHTS[self.quality]
        want = {"type": "want", "eye": self.audience.wanted, "ear": self.ear.audience.wanted, "height": height, "fps": 30, "bitrate": bitrate}
        if want != self.wants and self.socket:
            self.wants = want
            self.tell(want)
            if not want["eye"] and self.state in ("live", "starting"):
                self.to("off")
            elif want["eye"] and self.state == "off":
                self.to("starting")
            if not want["ear"] and self.ear.state in ("live", "starting"):
                self.ear.to("off")
            elif want["ear"] and self.ear.state == "off":
                self.ear.to("starting")
        self.tell({"type": "viewers", "count": max(self.audience.count, self.ear.audience.count)})

    def ask_quietly(self) -> None:
        if (self.wants.get("eye"), self.wants.get("ear")) != (self.audience.wanted, self.ear.audience.wanted):
            self.ask()

    def set_quality(self, quality: str) -> None:
        super().set_quality(quality)
        self.ask()

    def drive(self, lens: str | None, zoom: float | None, torch: bool | None) -> None:
        if not self.socket:
            raise Problem(409, "The phone isn't connected. Open Eyepatch on it.")
        if lens is not None and lens not in [x["id"] for x in self.info["lenses"]]:
            raise Problem(400, "The phone has no such lens.")
        order = {k: v for k, v in (("lens", lens), ("zoom", zoom), ("torch", torch)) if v is not None}
        self.tell({"type": "set"} | order)

    def out(self) -> dict[str, Any]:
        return super().out() | {"phone": self.info}

    # --- what the phone sends ---

    def state_from(self, m: dict[str, Any]) -> None:
        for k in ("lens", "zoom", "torch", "rotation", "battery", "charging"):
            if k in m:
                self.info[k] = m[k]
        self.changed()

    def piece(self, raw: bytes) -> None:
        if len(raw) < 12:
            return
        kind, turns, _, pts = struct.unpack_from(">BBHQ", raw)
        data = raw[12:]
        if kind == SOUND:
            return self.ear.arrived(data)
        if kind not in (CONFIG, KEY, DELTA):
            return
        turns %= 4
        if kind == CONFIG:
            self.config = record(kind, turns, pts, data)
        else:
            self.times.append(time.monotonic())
            if self.state != "live":
                self.to("live")
        if kind == KEY and self.config:  # each key frame carries the decoder's settings, so anyone can start there
            self.video.put(self.config + record(kind, turns, pts, data), True)
        elif kind != CONFIG:
            self.video.put(record(kind, turns, pts, data), False)
        if self.jpegs.wanted:
            with self.decode_bell:
                if kind == KEY:
                    self.decode_queue.clear()
                self.decode_queue.append((kind, turns, data))
                self.decode_bell.notify_all()
            if not self.decoding:
                self.decoding = True
                threading.Thread(target=self._decode, daemon=True, name=self.id).start()

    def _decode(self) -> None:
        """H.264 into JPEG, only while someone needs JPEG."""
        import av

        def fresh() -> Any:
            c = av.CodecContext.create("h264", "r")
            c.thread_type = "SLICE"  # frame threads would hold pictures back
            return c

        codec, ready, asked = fresh(), False, 0.0
        config = self.config[16:] if self.config else b""
        try:
            while self.jpegs.wanted and self.socket:
                with self.decode_bell:
                    if not self.decode_bell.wait_for(lambda: self.decode_queue, 1):
                        continue
                    batch = list(self.decode_queue)
                    self.decode_queue.clear()
                frame, turns = None, 0
                for kind, turns, data in batch:
                    if kind == CONFIG:
                        config = data
                        continue
                    if kind == KEY:
                        data, ready = config + data, True
                    if not ready:
                        if time.monotonic() - asked > 1:
                            asked = time.monotonic()
                            self.tell({"type": "key"})
                        continue
                    try:
                        for f in codec.decode(av.Packet(data)):
                            frame = f
                    except av.FFmpegError:
                        codec, ready = fresh(), False
                if frame is None:
                    continue
                im = frame.to_image()
                if turns:
                    im = im.transpose({1: 4, 2: 3, 3: 2}[turns])  # quarter turns clockwise, in Pillow's numbering
                out = io.BytesIO()
                im.save(out, "JPEG", quality=84)
                self.size = im.size
                self.pictures.put(out.getvalue())
        finally:
            self.decoding = False


def phone_id(uid: str) -> str:
    return "phone-" + hashlib.sha256(uid.encode()).hexdigest()[:8]


async def serve(eye: PhoneEye, ws: Any, hello: dict[str, Any], closed: asyncio.Event) -> None:
    """Runs one phone's connection until it ends."""
    if eye.socket:  # the same phone again, before its old connection was noticed as gone
        try:
            await eye.socket.close(4000)
        except RuntimeError:
            pass
    eye.loop, eye.outbox, eye.socket, eye.wants = asyncio.get_running_loop(), asyncio.Queue(), ws, {}
    eye.info |= {"model": str(hello.get("model", ""))[:60], "lenses": _lenses(hello.get("lenses")), "has_torch": bool(hello.get("has_torch"))}
    eye.state_from(hello)
    eye.to("off")
    eye.ear.to("off" if hello.get("mic", True) else "unplugged", "" if hello.get("mic", True) else "The phone's microphone isn't allowed")
    eye.ask()

    async def send() -> None:
        while True:
            await ws.send_json(await eye.outbox.get())  # type: ignore[union-attr]

    async def settle() -> None:  # the few seconds after the last viewer leaves pass without anyone telling us
        while True:
            await asyncio.sleep(1)
            eye.ask_quietly()

    async def receive() -> None:
        while True:
            m = await ws.receive()
            if m["type"] == "websocket.disconnect":
                return
            if m.get("bytes"):
                eye.piece(m["bytes"])
            elif m.get("text"):
                try:
                    told = json.loads(m["text"])
                except ValueError:
                    continue
                if isinstance(told, dict) and told.get("type") == "state":
                    eye.state_from(told)

    tasks = [asyncio.create_task(t) for t in (send(), settle(), receive(), closed.wait())]
    try:
        done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        for t in done:
            t.exception()  # a dropped line is how these end
    finally:
        for t in tasks:
            t.cancel()
        if eye.socket is ws:
            eye.socket = eye.outbox = None
            eye.config = b""
            eye.to("unplugged", "The phone isn't connected")
            eye.ear.to("unplugged", "The phone isn't connected")


def _lenses(raw: Any) -> list[dict[str, Any]]:
    out = []
    for x in raw if isinstance(raw, list) else []:
        if isinstance(x, dict) and "id" in x:
            out.append({"id": str(x["id"])[:20], "label": str(x.get("label", "Camera"))[:40], "facing": str(x.get("facing", "back"))[:10],
                        "min_zoom": float(x.get("min_zoom", 1)), "max_zoom": float(x.get("max_zoom", 1))})
    return out[:12]

