"""SQLite: the account, device keys, names people gave their cameras, and a short log. Never a picture, never sound."""

from __future__ import annotations

import hashlib
import hmac
import secrets
import sqlite3
import threading
import time
from pathlib import Path
from typing import Any

SESSION, KEY = "eps_", "epk_"
SESSION_DAYS = 30
MIN_PASSWORD = 10
SCOPES = ("full", "view")
KINDS = ("mac", "phone", "agent", "other")

SCHEMA = """
CREATE TABLE IF NOT EXISTS users(id INTEGER PRIMARY KEY, email TEXT UNIQUE NOT NULL, name TEXT NOT NULL, password TEXT NOT NULL,
  role TEXT NOT NULL, created_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS tokens(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, user_id INTEGER, name TEXT NOT NULL, device TEXT NOT NULL,
  scope TEXT NOT NULL, prefix TEXT NOT NULL, hash TEXT UNIQUE NOT NULL, created_at REAL NOT NULL, last_used_at REAL, expires_at REAL);
CREATE TABLE IF NOT EXISTS sources(id TEXT PRIMARY KEY, name TEXT, hidden INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS log(id INTEGER PRIMARY KEY, at REAL NOT NULL, who TEXT NOT NULL, what TEXT NOT NULL);
"""


class Problem(Exception):
    """Something to tell the person, with the HTTP status that fits."""

    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status, self.message = status, message


def _hash(raw: str) -> str:
    return hashlib.sha256(raw.encode()).hexdigest()


def hash_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    return f"scrypt${salt.hex()}${hashlib.scrypt(password.encode(), salt=salt, n=2**15, r=8, p=1, maxmem=64 << 20).hex()}"


def password_ok(stored: str, password: str) -> bool:
    _, salt, want = stored.split("$")
    got = hashlib.scrypt(password.encode(), salt=bytes.fromhex(salt), n=2**15, r=8, p=1, maxmem=64 << 20)
    return hmac.compare_digest(got.hex(), want)


_DECOY = hash_password(secrets.token_hex(8))  # a wrong email takes as long as a wrong password


class Store:
    def __init__(self, folder: Path, registration: str = "closed"):
        folder.mkdir(parents=True, exist_ok=True)
        self.registration = registration
        self.lock = threading.RLock()
        self.db = sqlite3.connect(folder / "eyepatch.sqlite", check_same_thread=False, isolation_level=None)
        self.db.row_factory = sqlite3.Row
        self.db.executescript("PRAGMA journal_mode=WAL;" + SCHEMA)
        self.fails: dict[str, list[float]] = {}
        self.codes: dict[str, tuple[float, str]] = {}  # pairing code -> (expires, scope)
        self._touched: dict[int, float] = {}

    def q(self, sql: str, *args: Any) -> list[dict[str, Any]]:
        with self.lock:
            return [dict(r) for r in self.db.execute(sql, args)]

    def x(self, sql: str, *args: Any) -> sqlite3.Cursor:
        with self.lock:
            return self.db.execute(sql, args)

    # --- guessing gets slower ---

    def throttle(self, key: str, limit: int = 10, window: float = 300) -> None:
        now = time.time()
        with self.lock:
            self.fails[key] = [t for t in self.fails.get(key, []) if now - t < window]
            if len(self.fails[key]) >= limit:
                raise Problem(429, "Too many wrong tries. Wait five minutes and try again.")

    def failed(self, key: str) -> None:
        with self.lock:
            self.fails.setdefault(key, []).append(time.time())

    # --- the account ---

    def needs_owner(self) -> bool:
        return not self.q("SELECT 1 FROM users LIMIT 1")

    def register(self, email: str, password: str, name: str = "") -> dict[str, Any]:
        email = (email or "").strip().lower()
        if "@" not in email or " " in email or len(email) > 200:
            raise Problem(400, "Enter a valid email address.")
        self.check_new(password)
        hashed = hash_password(password)
        with self.lock:
            first = self.needs_owner()
            if not first and self.registration != "open":
                raise Problem(403, "This hub already has its owner. Ask them to pair your device.")
            if self.q("SELECT 1 FROM users WHERE email=?", email):
                raise Problem(409, "There is an account with this email already.")
            self.x("INSERT INTO users(email,name,password,role,created_at) VALUES(?,?,?,?,?)", email,
                   (name or "").strip()[:60] or email.split("@")[0], hashed, "owner" if first else "member", time.time())
            return self.q("SELECT * FROM users WHERE email=?", email)[0]

    @staticmethod
    def check_new(password: str) -> None:
        if not MIN_PASSWORD <= len(password or "") <= 200:
            raise Problem(400, f"Use at least {MIN_PASSWORD} characters for the password.")

    def login(self, email: str, password: str, ip: str) -> dict[str, Any]:
        email = (email or "").strip().lower()
        self.throttle(f"{ip}|{email}")
        found = self.q("SELECT * FROM users WHERE email=?", email)
        if not password_ok(found[0]["password"] if found else _DECOY, password or "") or not found:
            self.failed(f"{ip}|{email}")
            raise Problem(401, "Wrong email or password.")
        return found[0]

    def set_password(self, user_id: int, new: str, keep: int | None = None) -> None:
        self.check_new(new)
        self.x("UPDATE users SET password=? WHERE id=?", hash_password(new), user_id)
        self.x("DELETE FROM tokens WHERE kind='session' AND user_id=? AND id IS NOT ?", user_id, keep)

    # --- tokens ---

    def issue(self, kind: str, name: str, device: str = "other", scope: str = "full", user_id: int | None = None) -> tuple[str, dict]:
        if scope not in SCOPES:
            raise Problem(400, "A key is either full or view.")
        raw = (SESSION if kind == "session" else KEY) + secrets.token_urlsafe(30)
        now = time.time()
        cur = self.x("INSERT INTO tokens(kind,user_id,name,device,scope,prefix,hash,created_at,expires_at) VALUES(?,?,?,?,?,?,?,?,?)",
                     kind, user_id, (name or "").strip()[:60] or "Device", device if device in KINDS else "other", scope, raw[:8],
                     _hash(raw), now, now + SESSION_DAYS * 86400 if kind == "session" else None)
        return raw, self.q("SELECT * FROM tokens WHERE id=?", cur.lastrowid)[0]

    def check(self, raw: str | None) -> dict[str, Any] | None:
        if not raw or not raw.startswith((SESSION, KEY)):
            return None
        found = self.q("SELECT t.*, u.email, u.name AS user_name, u.role FROM tokens t LEFT JOIN users u ON u.id=t.user_id WHERE hash=?", _hash(raw))
        if not found:
            return None
        t, now = found[0], time.time()
        if t["expires_at"] and now > t["expires_at"]:
            self.x("DELETE FROM tokens WHERE id=?", t["id"])
            return None
        if now - self._touched.get(t["id"], 0) > 300:
            self._touched[t["id"]] = now
            t["renew"] = t["kind"] == "session"
            self.x("UPDATE tokens SET last_used_at=?, expires_at=CASE WHEN kind='session' THEN ? END WHERE id=?",
                   now, now + SESSION_DAYS * 86400, t["id"])
        return t

    def devices(self) -> list[dict[str, Any]]:
        return self.q("SELECT id,name,device AS kind,scope,prefix,created_at,last_used_at FROM tokens WHERE kind='key' ORDER BY id")

    # --- pairing ---

    def new_code(self, scope: str) -> tuple[str, float]:
        if scope not in SCOPES:
            raise Problem(400, "A key is either full or view.")
        now = time.time()
        with self.lock:
            self.codes = {c: v for c, v in self.codes.items() if v[0] > now}
            code = f"{secrets.randbelow(10**6):06d}"
            self.codes[code] = (now + 600, scope)
        return code, now + 600

    def claim(self, code: str, name: str, device: str, ip: str) -> str:
        self.throttle(f"pair|{ip}")
        self.throttle("pair", 40)  # over every address: a six-digit code must not be guessable
        with self.lock:
            got = self.codes.pop("".join(ch for ch in str(code or "") if ch.isdigit()), None)
        if not got or got[0] < time.time():
            self.failed(f"pair|{ip}")
            self.failed("pair")
            raise Problem(400, "That code isn't right, or it's older than 10 minutes. Make a new one.")
        return self.issue("key", name, device, got[1])[0]

    # --- names and the log ---

    def named(self) -> dict[str, dict[str, Any]]:
        return {r["id"]: r for r in self.q("SELECT * FROM sources")}

    def rename(self, ident: str, name: str | None, hidden: bool | None) -> None:
        self.x("INSERT INTO sources(id,name) VALUES(?,NULL) ON CONFLICT DO NOTHING", ident)
        if name is not None:
            self.x("UPDATE sources SET name=? WHERE id=?", name.strip()[:60] or None, ident)
        if hidden is not None:
            self.x("UPDATE sources SET hidden=? WHERE id=?", int(hidden), ident)

    def note(self, who: str, what: str) -> None:
        self.x("INSERT INTO log(at,who,what) VALUES(?,?,?)", time.time(), who[:60], what[:300])
        self.x("DELETE FROM log WHERE id <= (SELECT MAX(id) FROM log) - 500")
