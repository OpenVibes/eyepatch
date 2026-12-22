"""Streams need a real server: the test client waits for a whole answer, and these never end."""

import re
import socket
import threading
import time

import httpx
import numpy as np
import pytest
import uvicorn

from conftest import OWNER
from eyepatch.app import create_app
from eyepatch.sound import FILTERS, Cleaner

A = "/api/v1"


@pytest.fixture
def live(config):
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    server = uvicorn.Server(uvicorn.Config(create_app(config), log_level="error", timeout_graceful_shutdown=1))
    t = threading.Thread(target=server.run, kwargs={"sockets": [s]}, daemon=True)
    t.start()
    while not server.started:
        time.sleep(0.02)
    with httpx.Client(base_url=f"http://127.0.0.1:{port}", headers={"X-Eyepatch": "1"}, timeout=10) as c:
        c.post(A + "/auth/register", json=OWNER).raise_for_status()
        yield c
    server.should_exit = True
    t.join(5)


def eye(c, ident):
    return next(e for e in c.get(A + "/sources").json()["eyes"] if e["id"] == ident)


def test_motion_jpeg_is_whole_pictures_and_stops_after_the_last_viewer(live):
    with live.stream("GET", A + "/eyes/cam-window/stream.mjpeg") as r:
        assert r.headers["content-type"].startswith("multipart/x-mixed-replace")
        data, pieces = b"", r.iter_raw()  # kept by name: a dropped iterator closes the connection
        for piece in pieces:
            data += piece
            if data.count(b"--frame") > 6:
                break
        for size, at in [(int(m[1]), m.end()) for m in re.finditer(rb"Content-Length: (\d+)\r\n\r\n", data)][:5]:
            assert data[at : at + 2] == b"\xff\xd8" and data[at + size - 2 : at + size] == b"\xff\xd9"
        assert eye(live, "cam-window")["viewers"] == 1
    end = time.monotonic() + 12
    while eye(live, "cam-window")["state"] != "off" and time.monotonic() < end:
        time.sleep(0.2)
    assert eye(live, "cam-window")["state"] == "off"


def test_sound_and_removing_a_device_ends_its_stream(live):
    made = live.post(A + "/devices", json={"name": "Watcher", "scope": "view"}).json()
    k = {"Authorization": "Bearer " + made["key"]}
    with httpx.Client(base_url=live.base_url, timeout=10) as c:
        with c.stream("GET", A + "/ears/ear-desk/stream.pcm", headers=k) as r:
            assert "48000" in r.headers["x-audio-format"]
            data, removed, ended = b"", False, False
            end = time.monotonic() + 8
            try:
                for piece in r.iter_raw():
                    data += piece
                    if len(data) > 48000 and not removed:
                        live.delete(f"{A}/devices/{made['device']['id']}").raise_for_status()
                        removed = True
                    if time.monotonic() > end:
                        break
                else:
                    ended = True
            except httpx.RemoteProtocolError:
                ended = True
            assert removed and ended
    x = np.frombuffer(data[: len(data) // 2 * 2], "<i2")
    assert np.abs(x).max() > 1000


@pytest.mark.skipif("rnnoise" not in FILTERS, reason="native/build.sh hasn't been run")
def test_the_noise_filter_keeps_the_voice_and_takes_the_hiss():
    rng, wash, t = np.random.default_rng(1), Cleaner(), np.arange(48000 * 4) / 48000
    pitch = 2 * np.pi * np.cumsum(120 + 18 * np.sin(2 * np.pi * 0.8 * t)) / 48000
    say = np.clip(np.sin(2 * np.pi * 2.6 * t) * 1.5, 0, 1) * (t < 2.5)
    voice = sum(np.sin(pitch * h) * np.exp(-(((h * 120 - 700) / 900) ** 2)) for h in range(1, 28)) * say * 0.12
    noisy = ((voice + rng.normal(0, 0.01, len(t))) * 32767).astype("<i2").tobytes()
    out = b"".join(wash(noisy[i : i + 1000]) for i in range(0, len(noisy), 1000))  # odd pieces on purpose
    wash.close()

    def level(pcm, a, b):
        return float(np.sqrt(np.mean((np.frombuffer(pcm, "<i2")[int(a * 48000) : int(b * 48000)] / 32768) ** 2)))

    assert abs(len(out) - len(noisy)) <= 960 * 2
    assert level(out, 0.5, 2.4) > level(noisy, 0.5, 2.4) / 2
    assert level(out, 3.2, 3.9) < level(noisy, 3.2, 3.9) / 5
