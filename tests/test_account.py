from fastapi.testclient import TestClient

from conftest import OWNER

A = "/api/v1"


def fresh(client):
    return TestClient(client.app, base_url="http://hub.test")


def test_nothing_is_open(client):
    for path in ("/sources", "/devices", "/eyes/cam-desk/frame.jpg", "/eyes/cam-desk/stream.mjpeg", "/ears/ear-desk/stream.pcm", "/activity"):
        assert client.get(A + path).status_code == 401, path
    assert client.post("/mcp/", json={}).status_code == 401
    assert client.get(A + "/health").json()["app"] == "eyepatch"


def test_first_account_then_closed(owner):
    s = owner.get(A + "/auth/state").json()
    assert s["signed_in"] and not s["needs_owner"] and s["user"]["role"] == "owner"
    r = fresh(owner).post(A + "/auth/register", json={**OWNER, "email": "other@example.com"})
    assert r.status_code == 403


def test_password_length_says_the_number(client):
    r = client.post(A + "/auth/register", json={**OWNER, "password": "short"})
    assert r.status_code == 400 and "10" in r.json()["error"]


def test_wrong_password_slows_down(owner):
    c = fresh(owner)
    codes = [c.post(A + "/auth/login", json={"email": OWNER["email"], "password": "wrong-wrong"}).status_code for _ in range(12)]
    assert codes[0] == 401 and codes[-1] == 429


def test_cookie_writes_need_the_header_and_our_origin(owner):
    del owner.headers["X-Eyepatch"]
    assert owner.post(A + "/pair", json={}).status_code == 403
    c = fresh(owner)
    r = c.post(A + "/auth/login", json={"email": OWNER["email"], "password": OWNER["password"]}, headers={"Origin": "http://evil.test"})
    assert r.status_code == 403


def test_pairing_code_works_once(owner):
    p = owner.post(A + "/pair", json={}).json()
    assert len(p["code"]) == 6 and p["code"] in p["link"]
    c = fresh(owner)
    r = c.post(A + "/pair/claim", json={"code": p["code"], "name": "Pocket", "kind": "phone"})
    assert r.status_code == 200
    k = {"Authorization": "Bearer " + r.json()["key"]}
    assert c.get(A + "/sources", headers=k).status_code == 200
    assert c.post(A + "/pair/claim", json={"code": p["code"], "name": "Again"}).status_code in (400, 401, 403, 404)
    # a device can't make more keys or remove others
    assert c.post(A + "/devices", json={"name": "x"}, headers=k).status_code == 403
    d = owner.get(A + "/devices").json()
    mine = next(x for x in d if x["name"] == "Pocket")
    assert owner.delete(f"{A}/devices/{mine['id']}").status_code == 200
    assert c.get(A + "/sources", headers=k).status_code == 401


def test_view_key_only_watches(owner, key):
    c, k = fresh(owner), key("view")
    assert c.get(A + "/eyes/cam-desk/frame.jpg", headers=k).status_code == 200
    assert c.post(A + "/eyes/cam-desk/quality", json={"quality": "1080p"}, headers=k).status_code == 403
    assert c.patch(A + "/eyes/cam-desk", json={"name": "x"}, headers=k).status_code == 403
    assert c.get(A + "/devices", headers=k).status_code == 403


def test_changing_the_password_signs_others_out(owner):
    c = fresh(owner)
    assert c.post(A + "/auth/login", json={"email": OWNER["email"], "password": OWNER["password"]}).status_code == 200
    assert owner.post(A + "/auth/password", json={"current": "nope-nope-nope", "new": "another-one-22"}).status_code == 401
    assert owner.post(A + "/auth/password", json={"current": OWNER["password"], "new": "another-one-22"}).status_code == 200
    assert c.get(A + "/sources").status_code == 401
    assert owner.get(A + "/sources").status_code == 200
