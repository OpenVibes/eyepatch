"""USB and built-in cameras on Linux, read straight from the kernel (V4L2). A camera opens for its first viewer and
closes a few seconds after its last one."""

from __future__ import annotations

import errno
import glob
import hashlib
import io
import mmap
import os
import select
import struct
import threading
import time
from collections import deque
from typing import Any

from PIL import Image, ImageFilter, ImageStat

from .flow import Audience, Latest
from .store import Problem

try:
    import fcntl
except ImportError:  # Windows has no cameras of this kind, but the demo still runs
    fcntl = None  # type: ignore[assignment]

SIZES = {"4K": (3840, 2160), "1440p": (2560, 1440), "1080p": (1920, 1080), "720p": (1280, 720), "480p": (848, 480)}
CAPTURE, MMAP = 1, 1


def _io(direction: int, nr: int, size: int) -> int:
    return direction << 30 | size << 16 | ord("V") << 8 | nr


QUERYCAP, ENUM_FMT, S_FMT, REQBUFS, QUERYBUF = _io(2, 0, 104), _io(3, 2, 64), _io(3, 5, 208), _io(3, 8, 20), _io(3, 9, 88)
QBUF, DQBUF, STREAMON, STREAMOFF, S_PARM = _io(3, 15, 88), _io(3, 17, 88), _io(1, 18, 4), _io(1, 19, 4), _io(3, 22, 204)
G_CTRL, S_CTRL, QUERYCTRL, QUERYMENU = _io(3, 27, 8), _io(3, 28, 8), _io(3, 36, 68), _io(3, 37, 44)
ENUM_SIZES = _io(3, 74, 44)
FOCUS, AUTOFOCUS = 0x9A090A, 0x9A090C
NEXT_CTRL, INACTIVE, READ_ONLY, WRITE_ONLY, DISABLED = 0x80000000, 0x10, 0x04, 0x40, 0x01
KINDS = {1: "int", 2: "bool", 3: "menu"}


def text(raw: bytes) -> str:
    return raw.split(b"\0")[0].decode(errors="replace").strip()


def find(wanted: str = "auto") -> list[dict[str, Any]]:
    """Every camera that can hand over pictures: its stable path, a short id that says nothing about the hardware, a name."""
    if wanted == "off" or fcntl is None:
        return []
    if wanted != "auto":
        paths = [p for pattern in wanted.split(",") for p in sorted(glob.glob(pattern.strip()))]
    else:
        paths = sorted(glob.glob("/dev/v4l/by-id/*-video-index*"))
        known = {os.path.realpath(p) for p in paths}
        paths += [p for p in sorted(glob.glob("/dev/video*")) if p not in known]
    out = []
    for path in paths:
        try:
            fd = os.open(path, os.O_RDWR | os.O_NONBLOCK | os.O_CLOEXEC)
        except OSError:
            continue
        try:
            cap = bytearray(104)
            fcntl.ioctl(fd, QUERYCAP, cap)
            if not struct.unpack_from("<I", cap, 88)[0] & 1:  # what this node itself can do: capture video
                continue
            formats, sizes = _formats(fd)
            if not formats & {b"MJPG", b"YUYV"}:
                continue
            name = text(bytes(cap[16:48])).split(":")[0].strip() or "Camera"
            out.append({"id": "cam-" + hashlib.sha256(path.encode()).hexdigest()[:8], "path": path, "name": name,
                        "qualities": [q for q, wh in SIZES.items() if wh in sizes] or ["720p"]})
        except OSError:
            continue
        finally:
            os.close(fd)
    return out


def _formats(fd: int) -> tuple[set[bytes], set[tuple[int, int]]]:
    formats, sizes = set(), set()
    for i in range(16):
        d = bytearray(64)
        struct.pack_into("<II", d, 0, i, CAPTURE)
        try:
            fcntl.ioctl(fd, ENUM_FMT, d)
        except OSError:
            break
        fmt = bytes(d[44:48])
        formats.add(fmt)
        if fmt != b"MJPG":
            continue
        for k in range(64):
            s = bytearray(44)
            struct.pack_into("<I4s", s, 0, k, fmt)
            try:
                fcntl.ioctl(fd, ENUM_SIZES, s)
            except OSError:
                break
            if struct.unpack_from("<I", s, 8)[0] == 1:
                sizes.add(struct.unpack_from("<II", s, 12))
    return formats, sizes


def sharpness(jpeg: bytes) -> float:
    """How much fine detail the middle of the picture has, whatever the brightness."""
    im = Image.open(io.BytesIO(jpeg))
    w, h = im.size
    im = im.convert("L").crop((w // 5, h // 5, w * 4 // 5, h * 4 // 5)).filter(ImageFilter.GaussianBlur(1))
    return ImageStat.Stat(im.filter(ImageFilter.FIND_EDGES)).var[0] / max(ImageStat.Stat(im).mean[0], 1) ** 2


class Device:
    """One open camera, sending Motion JPEG (or raw YUYV, which is packed into JPEG here)."""

    def __init__(self, path: str, size: tuple[int, int]):
        self.maps: list[mmap.mmap] = []
        self.fd = os.open(path, os.O_RDWR | os.O_NONBLOCK | os.O_CLOEXEC)
        try:
            for pix in (b"MJPG", b"YUYV"):
                fmt = bytearray(208)
                struct.pack_into("<I", fmt, 0, CAPTURE)
                struct.pack_into("<II4sI", fmt, 8, *size, pix, 0)
                fcntl.ioctl(self.fd, S_FMT, fmt)
                w, h, self.pix = struct.unpack_from("<II4s", fmt, 8)
                if self.pix == pix:
                    break
            else:
                raise OSError(errno.EINVAL, "This camera sends pictures in a format Eyepatch can't read")
            self.size = (w, h)
            parm = bytearray(204)
            struct.pack_into("<IIIII", parm, 0, CAPTURE, 0, 0, 1, 30)
            try:
                fcntl.ioctl(self.fd, S_PARM, parm)
            except OSError:
                pass
            req = bytearray(20)
            struct.pack_into("<III", req, 0, 4, CAPTURE, MMAP)
            fcntl.ioctl(self.fd, REQBUFS, req)
            for i in range(struct.unpack_from("<I", req)[0]):
                buf = self._buf(i)
                fcntl.ioctl(self.fd, QUERYBUF, buf)
                offset, length = struct.unpack_from("<I", buf, 64)[0], struct.unpack_from("<I", buf, 72)[0]
                self.maps.append(mmap.mmap(self.fd, length, offset=offset))
                fcntl.ioctl(self.fd, QBUF, buf)
            fcntl.ioctl(self.fd, STREAMON, struct.pack("<i", CAPTURE))
        except BaseException:
            self.close()
            raise

    @staticmethod
    def _buf(index: int = 0) -> bytearray:
        buf = bytearray(88)
        struct.pack_into("<II", buf, 0, index, CAPTURE)
        struct.pack_into("<I", buf, 60, MMAP)
        return buf

    def get(self, control: int) -> int:
        buf = bytearray(struct.pack("<Ii", control, 0))
        fcntl.ioctl(self.fd, G_CTRL, buf)
        return struct.unpack("<Ii", buf)[1]

    def set(self, control: int, value: int) -> None:
        fcntl.ioctl(self.fd, S_CTRL, bytearray(struct.pack("<Ii", control, value)))

    def controls(self) -> list[dict[str, Any]]:
        found, cid = [], NEXT_CTRL
        while True:
            q = bytearray(68)
            struct.pack_into("<I", q, 0, cid)
            try:
                fcntl.ioctl(self.fd, QUERYCTRL, q)
            except OSError:
                return found
            ident, kind = struct.unpack_from("<II", q, 0)
            low, high, step, default, flags = struct.unpack_from("<iiiiI", q, 40)
            cid = ident | NEXT_CTRL
            if kind not in KINDS or flags & (DISABLED | READ_ONLY | WRITE_ONLY):
                continue
            try:
                value = self.get(ident)
            except OSError:
                continue
            menu = []
            for i in range(low, high + 1) if kind == 3 else ():
                m = bytearray(44)
                struct.pack_into("<II", m, 0, ident, i)
                try:
                    fcntl.ioctl(self.fd, QUERYMENU, m)
                    menu.append({"value": i, "name": text(bytes(m[8:40]))})
                except OSError:
                    pass
            found.append({"id": ident, "name": text(bytes(q[8:40])), "kind": KINDS[kind], "min": low, "max": high, "step": step,
                          "default": default, "value": value, "inactive": bool(flags & INACTIVE), "menu": menu})

    def focus_range(self) -> tuple[int, int] | None:
        ctrl = bytearray(68)
        struct.pack_into("<I", ctrl, 0, FOCUS)
        try:
            fcntl.ioctl(self.fd, QUERYCTRL, ctrl)
            self.get(AUTOFOCUS)
            return struct.unpack_from("<ii", ctrl, 40)
        except OSError:
            return None

    def read(self, timeout: float = 4) -> bytes | None:
        """The next whole JPEG, or None for a damaged one."""
        if not select.select([self.fd], [], [], timeout)[0]:
            raise OSError(errno.ETIMEDOUT, "The camera stopped sending pictures")
        buf = self._buf()
        fcntl.ioctl(self.fd, DQBUF, buf)
        index, _, used, flags = struct.unpack_from("<IIII", buf)
        data = self.maps[index][:used]
        fcntl.ioctl(self.fd, QBUF, buf)
        if flags & 0x40:
            return None
        if self.pix == b"YUYV":
            return self._pack(data)
        if not data.startswith(b"\xff\xd8"):
            return None
        end = data.rfind(b"\xff\xd9")
        return data[: end + 2] if end > 0 else None

    def _pack(self, data: bytes) -> bytes | None:
        import numpy as np

        w, h = self.size
        if len(data) < w * h * 2:
            return None
        raw = np.frombuffer(data, np.uint8)[: w * h * 2].reshape(h, w * 2)
        u, v = (np.repeat(raw[:, i::4], 2, axis=1) for i in (1, 3))
        out = io.BytesIO()
        Image.fromarray(np.dstack([raw[:, ::2], u, v]), "YCbCr").save(out, "JPEG", quality=85)
        return out.getvalue()

    def close(self) -> None:
        try:
            fcntl.ioctl(self.fd, STREAMOFF, struct.pack("<i", CAPTURE))
        except OSError:
            pass
        for m in self.maps:
            m.close()
        os.close(self.fd)


class Eye:
    """What every kind of camera has in common."""

    kind = "usb"
    h264 = False

    def __init__(self, ident: str, name: str):
        self.id, self.name = ident, name
        self.audience, self.pictures = Audience(), Latest()
        self.state, self.message = "off", ""
        self.size: tuple[int, int] | None = None
        self.quality, self.qualities = "", []
        self.focus: dict[str, Any] | None = None
        self.times: deque[float] = deque(maxlen=60)
        self.thumb: bytes | None = None
        self.changed = lambda: None
        self.audience.changed = lambda: self.changed()

    def arrived(self, jpeg: bytes, size: tuple[int, int]) -> None:
        now = time.monotonic()
        if self.state != "live":
            self.to("live")
        self.size = size
        self.times.append(now)
        self.pictures.put(jpeg)

    def to(self, state: str, message: str = "") -> None:
        if state != "live" and self.pictures.value is not None:
            self.keep_thumb()
            self.pictures.put(None)
            self.times.clear()
        if (state, message) != (self.state, self.message):
            self.state, self.message = state, message
            self.changed()

    def keep_thumb(self) -> None:
        """A 320-pixel copy of the last picture, in memory only, for the picker."""
        jpeg = self.pictures.value
        if jpeg:
            try:
                im = Image.open(io.BytesIO(jpeg))
                im.draft("RGB", (640, 360))
                im.thumbnail((320, 320))
                out = io.BytesIO()
                im.convert("RGB").save(out, "JPEG", quality=74)
                self.thumb = out.getvalue()
            except OSError:
                pass

    @property
    def online(self) -> bool:
        return self.state != "unplugged"

    @property
    def fps(self) -> float:
        t = list(self.times)
        return round((len(t) - 1) / (t[-1] - t[0]), 1) if self.state == "live" and len(t) > 1 and t[-1] > t[0] else 0

    def out(self) -> dict[str, Any]:
        return {"id": self.id, "name": self.name, "kind": self.kind, "state": self.state, "message": self.message, "online": self.online,
                "size": self.size, "fps": self.fps, "viewers": self.audience.count, "quality": self.quality, "qualities": self.qualities,
                "focus": self.focus, "controls": self.kind == "usb", "h264": self.h264, "phone": None}

    def set_quality(self, quality: str) -> None:
        if quality not in self.qualities:
            raise Problem(400, f"This camera offers {', '.join(self.qualities) or 'one size only'}.")
        self.quality = quality
        self.changed()

    def _no(self, *_: Any) -> Any:
        raise Problem(409, "This camera can't do that from here.")

    set_focus = find_focus = set_control = reset_controls = _no

    def controls(self) -> list[dict[str, Any]]:
        return []


class UsbCamera(Eye):
    def __init__(self, found: dict[str, Any]):
        super().__init__(found["id"], found["name"])
        self.path, self.qualities = found["path"], found["qualities"]
        self.quality = "720p" if "720p" in self.qualities else self.qualities[-1]
        self.dev: Device | None = None
        self.dev_lock = threading.Lock()
        self.find_id = 0
        self.known: list[dict[str, Any]] = []  # the controls as last read
        self.chosen: dict[int, int] = {}  # set from outside; put back when the camera opens again
        self.gone = False
        threading.Thread(target=self._run, daemon=True, name=self.id).start()

    # --- focus and controls ---

    def _apply_focus(self, auto: bool, value: int | None = None) -> None:
        with self.dev_lock:
            if not self.dev or not self.focus:
                raise Problem(409, "The camera is off, or its lens can't be moved from here.")
            try:
                self.dev.set(AUTOFOCUS, int(auto))
                if not auto:
                    value = min(max(int(value or 0), self.focus["min"]), self.focus["max"])
                    self.dev.set(FOCUS, value)
            except OSError as e:
                raise Problem(409, e.strerror or str(e)) from None
            self.focus = self.focus | {"auto": auto} | ({} if auto else {"value": value})

    def set_focus(self, auto: bool, value: int | None = None) -> None:
        self.find_id += 1  # stops a sweep that's still running
        self._apply_focus(auto, value)
        if self.focus:
            self.focus["finding"] = False
        self.changed()

    def controls(self) -> list[dict[str, Any]]:
        with self.dev_lock:
            if self.dev:
                try:
                    self.known = self.dev.controls()
                except OSError:
                    pass
            return [c | ({"value": self.chosen[c["id"]]} if not self.dev and c["id"] in self.chosen else {}) for c in self.known]

    def set_control(self, ident: int, value: int) -> None:
        c = next((c for c in self.known or self.controls() if c["id"] == ident), None)
        if not c:
            raise Problem(404, "The camera has no such control. Watch it once so its controls can be read.")
        value = min(max(value, c["min"]), c["max"])
        if ident in (FOCUS, AUTOFOCUS) and self.focus:
            auto = bool(value) if ident == AUTOFOCUS else False
            return self.set_focus(auto, None if auto else (value if ident == FOCUS else self.focus["value"]))
        with self.dev_lock:
            if self.dev:
                try:
                    self.dev.set(ident, value)
                except OSError as e:
                    raise Problem(409, e.strerror or str(e)) from None
        self.chosen[ident] = value

    def reset_controls(self) -> None:
        self.chosen.clear()
        with self.dev_lock:
            # Switches and menus first: a value set by hand only sticks once its automatic mode is off.
            for c in sorted(self.known, key=lambda c: c["kind"] == "int"):
                if self.dev and c["id"] not in (FOCUS, AUTOFOCUS):
                    try:
                        self.dev.set(c["id"], c["default"])
                    except OSError:
                        pass

    def find_focus(self) -> None:
        if not self.dev or not self.focus:
            raise Problem(409, "The camera is off, or its lens can't be moved from here.")
        self.find_id += 1
        before = dict(self.focus)
        self.focus["finding"] = True
        self.changed()
        threading.Thread(target=self._find, args=(self.find_id, before), daemon=True).start()

    def _find(self, me: int, before: dict[str, Any]) -> None:
        """Steps through the whole range, then again in small steps around the sharpest point."""
        low, high = before["min"], before["max"]

        def move(value: int, settle: float) -> None:
            if me != self.find_id:
                raise InterruptedError
            self._apply_focus(False, value)
            time.sleep(settle)

        def scan(positions: list[int]) -> int:
            move(max(low, positions[0] - 60), 0.6)  # always upwards: the lens rests elsewhere coming down
            scores = {}
            for p in positions:
                move(p, 0.4)
                seq, got = self.pictures.seq, []
                for _ in range(3):
                    seq, jpeg = self.pictures.next(seq)
                    if jpeg:
                        got.append(sharpness(jpeg))
                if got:
                    scores[p] = sorted(got)[len(got) // 2]
            return max(scores, key=scores.get)  # type: ignore[arg-type]

        try:
            with self.audience:
                best = scan(list(range(low, high + 1, max((high - low) // 16, 1))))
                fine = max((high - low) // 48, 1)
                best = scan([p for p in range(best - 3 * fine, best + 3 * fine + 1, fine) if low <= p <= high])
                move(max(low, best - 60), 0.4)
                move(best, 0)
        except InterruptedError:
            return
        except (Problem, OSError, ValueError):
            try:
                if me == self.find_id:
                    self._apply_focus(before["auto"], before["value"])
            except Problem:
                pass
        finally:
            if me == self.find_id and self.focus:
                self.focus["finding"] = False
                self.changed()

    # --- capture ---

    def _run(self) -> None:
        while not self.gone:
            self.audience.wait()
            if self.gone:
                return
            try:
                self._capture()
                if not self.audience.wanted:
                    self.to("off")
            except Exception as e:  # noqa: BLE001 - whatever the driver does, the thread must live on
                code = getattr(e, "errno", None)
                if code in (errno.ENOENT, errno.ENODEV, errno.ENXIO):
                    self.to("unplugged", "The camera isn't plugged in")
                elif code == errno.EBUSY:
                    self.to("busy", "Another program on that computer is using the camera")
                else:
                    self.to("error", getattr(e, "strerror", None) or str(e))
                time.sleep(1.5)

    def _capture(self) -> None:
        quality = self.quality
        self.to("starting")
        dev = Device(self.path, SIZES[quality])
        try:
            self._adopt(dev)
            while self.audience.wanted and quality == self.quality and not self.gone:
                jpeg = dev.read()
                if jpeg:
                    self.arrived(jpeg, dev.size)
        finally:
            with self.dev_lock:
                self.dev = None
                dev.close()

    def _adopt(self, dev: Device) -> None:
        """Puts remembered settings back, or reads the camera's own the first time."""
        limits = dev.focus_range()
        if limits and self.focus:
            dev.set(AUTOFOCUS, int(self.focus["auto"]))
            if not self.focus["auto"]:
                dev.set(FOCUS, self.focus["value"])
        elif limits:
            self.focus = {"auto": bool(dev.get(AUTOFOCUS)), "value": dev.get(FOCUS), "min": limits[0], "max": limits[1], "finding": False}
        else:
            self.focus = None
        self.known = dev.controls()
        kinds = {c["id"]: c["kind"] for c in self.known}
        for ident, value in sorted(self.chosen.items(), key=lambda kv: kinds.get(kv[0]) == "int"):
            try:
                dev.set(ident, value)
            except OSError:
                pass
        with self.dev_lock:
            self.dev = dev
