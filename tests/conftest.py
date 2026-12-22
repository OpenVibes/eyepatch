import pytest
from fastapi.testclient import TestClient

from eyepatch.app import create_app
from eyepatch.config import Config

OWNER = {"email": "sam@example.com", "password": "ten-letters-1", "name": "Sam"}


@pytest.fixture
def config(tmp_path):
    return Config(data=tmp_path, name="Test hub", demo=True)


@pytest.fixture
def client(config):
    with TestClient(create_app(config), base_url="http://hub.test") as c:
        c.headers["X-Eyepatch"] = "1"
        yield c


@pytest.fixture
def owner(client):
    r = client.post("/api/v1/auth/register", json=OWNER)
    assert r.status_code == 200, r.text
    return client


@pytest.fixture
def key(owner):
    def make(scope="full", kind="other", name="Test key"):
        r = owner.post("/api/v1/devices", json={"name": name, "kind": kind, "scope": scope})
        assert r.status_code == 200, r.text
        return {"Authorization": "Bearer " + r.json()["key"]}

    return make
