import io
import json
import struct
import threading
import time

import av
import numpy as np
import pytest
from PIL import Image
from starlette.websockets import WebSocketDisconnect


A = "/api/v1"


def get(rows, ident):
    return next(r for r in rows if r["id"] == ident)


def until(check, seconds=6):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if check():
            return True
        time.sleep(0.05)
    return False


def test_cameras_and_microphones_are_separate_lists(owner):
    s = owner.get(A + "/sources").json()
    assert {e["id"] for e in s["eyes"]} == {"cam-desk", "cam-window", "cam-shelf", "phone-pocket"}
    assert {e["id"] for e in s["ears"]} == {"ear-desk", "ear-headset", "ear-phone-pocket"}
    assert s["hub"]["name"] == "Test hub"


def test_a_picture_turns_the_camera_on_and_off(owner):
    r = owner.get(A + "/eyes/cam-desk/frame.jpg")
    assert Image.open(io.BytesIO(r.content)).size == (1280, 720)
    assert get(owner.get(A + "/sources").json()["eyes"], "cam-desk")["state"] == "live"
    assert owner.get(A + "/eyes/nope/frame.jpg").status_code == 404


def test_names_hiding_and_controls(owner):
    r = owner.patch(A + "/eyes/cam-desk", json={"name": "Bench"})
    assert r.json()["name"] == "Bench"
    assert owner.patch(A + "/ears/ear-desk", json={"hidden": True}).json()["hidden"] is True
    assert owner.patch(A + "/eyes/cam-desk", json={"name": ""}).json()["name"] == "Desk camera"
    assert owner.patch(A + "/nonsense/cam-desk", json={"name": "x"}).status_code == 404
    c = owner.post(A + "/eyes/cam-desk/controls", json={"id": 1, "value": 900}).json()
    assert get(c, 1)["value"] == 64
    assert get(owner.delete(A + "/eyes/cam-desk/controls").json(), 1)["value"] == 0
    assert owner.post(A + "/eyes/cam-desk/controls", json={"id": "x", "value": 1}).status_code == 400
    assert owner.post(A + "/eyes/cam-desk/focus", json={"mode": "set", "value": 300}).json()["focus"]["value"] == 300
    assert owner.post(A + "/eyes/cam-desk/focus", json={"mode": "??"}).status_code == 400
    assert owner.post(A + "/eyes/cam-shelf/phone", json={"zoom": 2}).status_code == 409


def test_events_tell_about_changes(owner):
    with owner.websocket_connect("ws://hub.test" + A + "/events", headers={"origin": "http://hub.test", "host": "hub.test"}) as ws:
        assert ws.receive_json()["type"] == "sources"
        owner.patch(A + "/eyes/cam-desk", json={"name": "Bench"})
        names = []
        for _ in range(4):
            names.append(get(ws.receive_json()["eyes"], "cam-desk")["name"])
            if "Bench" in names:
                break
        assert "Bench" in names


def test_a_socket_from_another_page_is_refused(owner):
    with pytest.raises(WebSocketDisconnect):
        with owner.websocket_connect("ws://hub.test" + A + "/events", headers={"origin": "http://evil.test", "host": "hub.test"}) as ws:
            ws.receive_json()


def test_a_mac_can_be_worked_from_here(owner, key):
    assert owner.post(A + "/studios/any/do", json={"action": "mute"}).status_code == 404
    with owner.websocket_connect("ws://hub.test" + A + "/studio", headers=key(kind="mac", name="Mac")) as ws:
        ws.send_json({"type": "hello", "name": "Studio Mac"})
        ws.send_json({"type": "state", "state": {"scene": "Wide", "muted": False}})
        assert until(lambda: (owner.get(A + "/sources").json()["studios"] or [{}])[0].get("state") == {"scene": "Wide", "muted": False})
        s = owner.get(A + "/sources").json()["studios"][0]
        assert s["name"] == "Studio Mac"
        assert owner.post(f"{A}/studios/{s['id']}/do", json={"action": "scene", "value": "Close"}).status_code == 200
        assert ws.receive_json() == {"type": "do", "action": "scene", "value": "Close"}
        assert owner.post(f"{A}/studios/{s['id']}/do", json={"action": "format disk"}).status_code == 400
    assert until(lambda: owner.get(A + "/sources").json()["studios"] == [])


def h264_frames(n=40, size=(640, 360)):
    """What a phone's encoder would send: Annex B pictures, a key frame first."""
    enc = av.CodecContext.create("libx264", "w")
    enc.width, enc.height, enc.pix_fmt, enc.framerate, enc.time_base = *size, "yuv420p", 30, __import__("fractions").Fraction(1, 30)
    enc.options = {"preset": "ultrafast", "tune": "zerolatency", "g": "15", "bf": "0"}
    enc.flags |= 1 << 22  # the settings apart from the pictures, as Android's encoder gives them
    enc.open()
    out = [(1, bytes(enc.extradata))]
    for i in range(n):
        a = np.zeros((size[1], size[0], 3), np.uint8)
        a[:, : 16 * (i % 40) + 16] = (200, 90, 30)
        for p in enc.encode(av.VideoFrame.from_ndarray(a, format="rgb24")):
            out.append((2 if p.is_keyframe else 3, bytes(p)))
    return out


def test_a_phone_becomes_a_camera_and_a_microphone(owner, key):
    phone, viewer = key(kind="phone", name="Pocket"), key("view")
    with owner.websocket_connect("ws://hub.test" + A + "/phone", headers=phone) as ws:
        ws.send_json({"type": "hello", "uid": "abc", "name": "My phone", "model": "Test 1",
                      "lenses": [{"id": "0", "label": "Main", "facing": "back", "min_zoom": 1, "max_zoom": 8}], "has_torch": True, "mic": True})
        assert until(lambda: any(e["name"] == "My phone" for e in owner.get(A + "/sources").json()["eyes"]))
        eye = next(e for e in owner.get(A + "/sources").json()["eyes"] if e["name"] == "My phone")
        assert eye["kind"] == "phone" and eye["h264"] and eye["online"] and eye["state"] == "off"
        assert any(e["eye"] == eye["id"] for e in owner.get(A + "/sources").json()["ears"])
        got = {}

        def look():
            got["r"] = owner.get(f"{A}/eyes/{eye['id']}/frame.jpg", headers=viewer)

        t = threading.Thread(target=look)
        t.start()
        want = ws.receive_json()
        while not (want["type"] == "want" and want["eye"]):
            want = ws.receive_json()
        assert want["ear"] is False  # the microphone stays off when only the picture is wanted
        frames = h264_frames()
        for i in range(120):
            kind, data = frames[i % len(frames)]
            ws.send_bytes(struct.pack(">BBHQ", kind, 0, 0, i * 33_333) + data)
            time.sleep(0.02)
            if not t.is_alive():
                break
        t.join(10)
        assert got["r"].status_code == 200
        im = Image.open(io.BytesIO(got["r"].content)).convert("RGB")
        assert im.size == (640, 360) and im.getpixel((4, 180))[0] > 150
        r = owner.post(f"{A}/eyes/{eye['id']}/phone", json={"zoom": 2.5, "torch": True})
        assert r.status_code == 200
        while True:
            m = ws.receive_json()
            if m["type"] == "set":
                assert m["zoom"] == 2.5 and m["torch"] is True
                break
    assert until(lambda: not get(owner.get(A + "/sources").json()["eyes"], eye["id"])["online"])
    assert owner.delete(f"{A}/eyes/{eye['id']}").status_code == 200
    assert owner.delete(f"{A}/eyes/cam-desk").status_code == 409


def test_agents_see_the_same_things(owner, key):
    def call(name, args=None, k=None):
        r = owner.post("/mcp/", headers={**(k or full), "Accept": "application/json, text/event-stream"},
                       json={"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": name, "arguments": args or {}}})
        assert r.status_code == 200, r.text
        return r.json()["result"]

    full, view = key(kind="agent", name="Agent"), key("view", "agent", "Watcher")
    assert len(json.loads(call("overview")["content"][0]["text"])["eyes"]) == 4
    assert call("look", {"eye": "window"}, view)["content"][0]["mimeType"] == "image/jpeg"
    bad = call("set_control", {"eye": "desk", "control": "Brightness", "value": 9}, view)
    assert bad["isError"] and "only watch" in bad["content"][0]["text"]
    assert not call("set_control", {"eye": "desk", "control": "Brightness", "value": 9}).get("isError")
    assert get(owner.get(A + "/eyes/cam-desk/controls").json(), 1)["value"] == 9
    assert any(r["who"] == "Agent" for r in owner.get(A + "/activity").json())
    assert call("look", {"eye": "camera"})["isError"]  # three cameras match
