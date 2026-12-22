"""The hub's web server: REST under /api/v1, live streams, sockets, the web app and MCP."""

from __future__ import annotations

import asyncio
import contextlib
import json
import os
import time
from pathlib import Path
from typing import Any, AsyncIterator
from urllib.parse import quote, urlsplit

from fastapi import Body, Depends, FastAPI, Request, Response, WebSocket
from fastapi.responses import JSONResponse, RedirectResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles
from starlette.websockets import WebSocketDisconnect

from . import CONTRACT, __version__
from .config import Config
from .flow import Audience
from .hub import Hub, Studio
from .phones import serve
from .sound import RNNOISE, Cleaner
from .store import KINDS, MIN_PASSWORD, SESSION_DAYS, Problem, Store

COOKIE = "eyepatch_session"
WEB = Path(__file__).with_name("web")
ROOT = Path(__file__).parents[1]  # the backdrops and the landing page live beside the package
API = "/api/v1"


def create_app(config: Config | None = None) -> FastAPI:
    config = config or Config()
    store = Store(config.data, config.registration)
    hub = Hub(config, store)
    closers: dict[int, set[asyncio.Event]] = {}  # device id -> its open connections

    from .mcp_tools import Tools

    tools = Tools(hub, store)

    @contextlib.asynccontextmanager
    async def life(app: FastAPI) -> AsyncIterator[None]:
        hub.loop = asyncio.get_running_loop()

        async def watch_sound() -> None:
            while True:
                await asyncio.sleep(20)
                tries = store.q("SELECT COUNT(*) AS n FROM log WHERE who='hub' AND what='restarted for sound' AND at>?", time.time() - 3600)[0]["n"]
                if tries < 3 and hub.sound_missing():
                    store.note("hub", "restarted for sound")
                    print("the sound server appeared after this container started: restarting to see it", flush=True)
                    os._exit(75)

        task = asyncio.create_task(watch_sound())
        async with tools.running():
            yield
        task.cancel()
        hub.stopping.set()

    app = FastAPI(title="Eyepatch", version=__version__, docs_url="/api/docs", openapi_url="/api/openapi.json", redoc_url=None, lifespan=life)
    app.state.hub, app.state.store, app.state.config = hub, store, config

    @app.exception_handler(Problem)
    async def problem(_: Request, e: Problem) -> JSONResponse:
        return JSONResponse({"error": e.message}, e.status)

    @app.middleware("http")
    async def headers(request: Request, call_next: Any) -> Response:
        response = await call_next(request)
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
        response.headers.setdefault("X-Frame-Options", "SAMEORIGIN")
        path = request.url.path
        if path.startswith("/api/"):
            response.headers["Cache-Control"] = "no-store"
        elif path.startswith("/app/") and "/vendor/" not in path and "/backdrops/" not in path:
            response.headers["Cache-Control"] = "no-cache"
        fresh = getattr(request.state, "renew", None)
        if fresh:
            put_cookie(response, fresh)
        return response

    # --- who is asking ---

    def put_cookie(response: Response, raw: str) -> None:
        response.set_cookie(COOKIE, raw, max_age=SESSION_DAYS * 86400, httponly=True, samesite="strict", path="/")

    def bearer(headers: Any) -> str | None:
        value = headers.get("authorization", "")
        return value[7:].strip() if value.lower().startswith("bearer ") else None

    def signed_in(request: Request) -> dict[str, Any]:
        raw = bearer(request.headers)
        cookie = None if raw else request.cookies.get(COOKIE)
        t = store.check(raw or cookie)
        if not t:
            raise Problem(401, "Sign in first.")
        if cookie and request.method not in ("GET", "HEAD") and request.headers.get("x-eyepatch") != "1":
            raise Problem(403, "This request didn't come from Eyepatch.")
        if cookie and t.get("renew"):
            request.state.renew = cookie
        return t

    def full(t: dict[str, Any] = Depends(signed_in)) -> dict[str, Any]:
        if t["scope"] != "full":
            raise Problem(403, "This key can only watch and listen.")
        return t

    def person(t: dict[str, Any] = Depends(full)) -> dict[str, Any]:
        if t["kind"] != "session":
            raise Problem(403, "Sign in with the account to change this.")
        return t

    def who(t: dict[str, Any]) -> str:
        return t["user_name"] if t["kind"] == "session" else t["name"]

    async def open_socket(ws: WebSocket, need: str) -> dict[str, Any] | None:
        """Checks a socket's caller. Browsers send their cookie with a socket from any page, so the page must be ours."""
        raw = bearer(ws.headers)
        cookie = None if raw else ws.cookies.get(COOKIE)
        origin = ws.headers.get("origin")
        ours = not cookie or (origin and urlsplit(origin).netloc == ws.headers.get("host"))
        t = store.check(raw or cookie) if ours else None
        if not t or (need == "full" and t["scope"] != "full"):
            await ws.close(4401)
            return None
        await ws.accept()
        return t

    @contextlib.contextmanager
    def held(t: dict[str, Any]) -> Any:
        """Ends the connection when its device is removed or its session is signed out."""
        gone = asyncio.Event()
        closers.setdefault(t["id"], set()).add(gone)
        try:
            yield gone
        finally:
            closers[t["id"]].discard(gone)

    def hang_up(ids: list[int]) -> None:
        for i in ids:
            for e in closers.get(i, set()):
                e.set()

    # --- the account ---

    def user_out(u: dict[str, Any]) -> dict[str, Any]:
        return {"email": u["email"], "name": u.get("user_name") or u["name"], "role": u["role"]}

    @app.get(API + "/health")
    async def health() -> dict[str, Any]:
        return {"app": "eyepatch", "version": __version__, "contract": CONTRACT}

    @app.get(API + "/auth/state")
    async def auth_state(request: Request) -> dict[str, Any]:
        t = store.check(bearer(request.headers) or request.cookies.get(COOKIE))
        out = {"needs_owner": store.needs_owner(), "signed_in": bool(t), "min_password": MIN_PASSWORD, "hub": config.name}
        return out | ({"user": user_out(t)} if t and t["user_id"] else {})

    def begin(u: dict[str, Any], request: Request, response: Response) -> dict[str, Any]:
        raw, _ = store.issue("session", request.headers.get("user-agent", "Browser")[:60], user_id=u["id"])
        put_cookie(response, raw)
        return {"token": raw, "user": user_out(u)}

    def from_app(request: Request) -> None:
        origin = request.headers.get("origin")
        if origin and urlsplit(origin).netloc != request.headers.get("host"):
            raise Problem(403, "This request came from another site.")

    @app.post(API + "/auth/register")
    def register(request: Request, response: Response, body: dict = Body()) -> dict[str, Any]:
        from_app(request)
        u = store.register(str(body.get("email", "")), str(body.get("password", "")), str(body.get("name", "")))
        store.note(u["name"], "made the account")
        return begin(u, request, response)

    @app.post(API + "/auth/login")
    def login(request: Request, response: Response, body: dict = Body()) -> dict[str, Any]:
        from_app(request)
        return begin(store.login(str(body.get("email", "")), str(body.get("password", "")), request.client.host if request.client else ""), request, response)

    @app.post(API + "/auth/logout")
    async def logout(response: Response, t: dict = Depends(signed_in)) -> dict[str, bool]:
        if t["kind"] == "session":
            store.x("DELETE FROM tokens WHERE id=?", t["id"])
            hang_up([t["id"]])
        response.delete_cookie(COOKIE, path="/")
        return {"ok": True}

    @app.post(API + "/auth/everywhere")
    async def everywhere(response: Response, t: dict = Depends(person)) -> dict[str, bool]:
        ids = [r["id"] for r in store.q("SELECT id FROM tokens WHERE kind='session' AND user_id=?", t["user_id"])]
        store.x("DELETE FROM tokens WHERE kind='session' AND user_id=?", t["user_id"])
        hang_up(ids)
        response.delete_cookie(COOKIE, path="/")
        return {"ok": True}

    @app.post(API + "/auth/password")
    def password(t: dict = Depends(person), body: dict = Body()) -> dict[str, bool]:
        store.login(t["email"], str(body.get("current", "")), "password")
        store.set_password(t["user_id"], str(body.get("new", "")), t["id"])
        return {"ok": True}

    # --- devices ---

    @app.get(API + "/devices")
    async def devices(_: dict = Depends(full)) -> list[dict[str, Any]]:
        return store.devices()

    @app.post(API + "/devices")
    async def add_device(t: dict = Depends(person), body: dict = Body()) -> dict[str, Any]:
        raw, row = store.issue("key", str(body.get("name", "")), str(body.get("kind", "agent")), str(body.get("scope", "full")), t["user_id"])
        store.note(who(t), f"made a key for {row['name']}")
        return {"key": raw, "device": next(d for d in store.devices() if d["id"] == row["id"])}

    @app.delete(API + "/devices/{ident}")
    async def drop_device(ident: int, t: dict = Depends(person)) -> dict[str, bool]:
        row = next((d for d in store.devices() if d["id"] == ident), None)
        if not row:
            raise Problem(404, "There is no such device.")
        store.x("DELETE FROM tokens WHERE id=? AND kind='key'", ident)
        hang_up([ident])
        store.note(who(t), f"removed {row['name']}")
        return {"ok": True}

    @app.post(API + "/pair")
    async def pair(request: Request, t: dict = Depends(person), body: dict = Body(default={})) -> dict[str, Any]:
        code, until = store.new_code(str(body.get("scope", "full")))
        base = config.url or str(request.base_url).rstrip("/")
        return {"code": code, "expires_at": until, "server": base, "link": f"eyepatch://pair?server={quote(base, safe='')}&code={code}"}

    @app.post(API + "/pair/claim")
    async def claim(request: Request, body: dict = Body()) -> dict[str, Any]:
        kind = str(body.get("kind", "other"))
        name = str(body.get("name", ""))[:60]
        key = store.claim(str(body.get("code", "")), name, kind if kind in KINDS else "other", request.client.host if request.client else "")
        store.note(name or "A device", "was paired")
        hub.changed()
        return {"key": key, "hub": {"name": config.name}}

    # --- eyes and ears ---

    @app.get(API + "/sources")
    async def sources(_: dict = Depends(signed_in)) -> dict[str, Any]:
        return hub.out()

    async def stream(source: AsyncIterator[bytes], t: dict[str, Any], *audiences: Audience) -> AsyncIterator[bytes]:
        with contextlib.ExitStack() as stack, held(t) as gone:
            for a in audiences:
                stack.enter_context(a)
            it, stop = source.__aiter__(), asyncio.create_task(gone.wait())
            step: Any = stop
            try:
                while True:
                    step = asyncio.ensure_future(it.__anext__())
                    await asyncio.wait({step, stop}, return_when=asyncio.FIRST_COMPLETED)
                    if stop.done():
                        return
                    yield step.result()
            except StopAsyncIteration:
                return
            finally:
                stop.cancel()
                step.cancel()
                await asyncio.gather(step, return_exceptions=True)  # the source can only be closed once it stands still
                await it.aclose()  # type: ignore[attr-defined]

    def watching(eye: Any) -> list[Audience]:
        return [eye.audience] + ([eye.jpegs] if hasattr(eye, "jpegs") else [])

    @app.get(API + "/eyes/{ident}/stream.mjpeg")
    async def mjpeg(ident: str, t: dict = Depends(signed_in)) -> StreamingResponse:
        eye = hub.eye(ident)

        async def parts() -> AsyncIterator[bytes]:
            yield b"--frame\r\n"
            async for jpeg in eye.pictures.follow():
                # The boundary goes right after the picture so browsers show it at once.
                yield b"Content-Type: image/jpeg\r\nContent-Length: %d\r\n\r\n" % len(jpeg) + jpeg + b"\r\n--frame\r\n"

        return StreamingResponse(stream(parts(), t, *watching(eye)), media_type="multipart/x-mixed-replace; boundary=frame")

    @app.get(API + "/eyes/{ident}/h264")
    async def h264(ident: str, t: dict = Depends(signed_in)) -> StreamingResponse:
        eye = hub.eye(ident)
        if not eye.h264:
            raise Problem(409, "This camera sends Motion JPEG only.")

        async def pieces() -> AsyncIterator[bytes]:
            tap = eye.video.tap()  # type: ignore[attr-defined]
            eye.tell({"type": "key"})  # type: ignore[attr-defined]
            async for piece in tap:
                yield piece

        return StreamingResponse(stream(pieces(), t, eye.audience), media_type="application/octet-stream")

    async def one_picture(ident: str) -> bytes:
        eye = hub.eye(ident)
        with contextlib.ExitStack() as stack:
            for a in watching(eye):
                stack.enter_context(a)
            seq = eye.pictures.seq if eye.state == "live" else -1
            _, jpeg = await asyncio.to_thread(eye.pictures.next, seq, 8)
        if not jpeg:
            raise Problem(503, eye.message or "No picture came from the camera.")
        return jpeg

    tools.one_picture = one_picture

    @app.get(API + "/eyes/{ident}/frame.jpg")
    async def frame(ident: str, _: dict = Depends(signed_in)) -> Response:
        return Response(await one_picture(ident), media_type="image/jpeg")

    @app.get(API + "/eyes/{ident}/thumb.jpg")
    async def thumb(ident: str, _: dict = Depends(signed_in)) -> Response:
        eye = hub.eye(ident)
        if eye.state == "live" and not eye.thumb:
            await asyncio.to_thread(eye.keep_thumb)
        if not eye.thumb:
            raise Problem(404, "No picture yet.")
        return Response(eye.thumb, media_type="image/jpeg")

    @app.get(API + "/ears/{ident}/stream.pcm")
    async def pcm(ident: str, clean: str = "off", t: dict = Depends(signed_in)) -> StreamingResponse:
        ear = hub.ear(ident)
        if clean not in ("off", "rnnoise") or (clean == "rnnoise" and not RNNOISE):
            raise Problem(400, "This hub has no such noise filter.")

        async def pieces() -> AsyncIterator[bytes]:
            wash = Cleaner() if clean == "rnnoise" else None
            try:
                async for piece in ear.sound.tap():
                    piece = wash(piece) if wash else piece
                    if piece:
                        yield piece
            finally:
                if wash:
                    wash.close()

        return StreamingResponse(stream(pieces(), t, ear.audience), media_type="application/octet-stream",
                                 headers={"X-Audio-Format": "s16le; rate=48000; channels=1"})

    @app.patch(API + "/{what}/{ident}")
    async def rename(what: str, ident: str, t: dict = Depends(full), body: dict = Body()) -> dict[str, Any]:
        if what not in ("eyes", "ears"):
            raise Problem(404, "There is no such thing.")
        source = hub.eye(ident) if what == "eyes" else hub.ear(ident)
        name = body.get("name")
        hidden = body.get("hidden")
        store.rename(source.id, None if name is None else str(name), None if hidden is None else bool(hidden))
        if name:
            store.note(who(t), f"named {source.name} “{str(name).strip()[:60]}”")
        hub.changed()
        return next(x for x in hub.out()[what] if x["id"] == ident)

    @app.delete(API + "/eyes/{ident}")
    async def forget(ident: str, t: dict = Depends(full)) -> dict[str, bool]:
        hub.forget(ident)
        return {"ok": True}

    def eye_out(ident: str) -> dict[str, Any]:
        return next(x for x in hub.out()["eyes"] if x["id"] == ident)

    @app.post(API + "/eyes/{ident}/quality")
    def quality(ident: str, _: dict = Depends(full), body: dict = Body()) -> dict[str, Any]:
        hub.eye(ident).set_quality(str(body.get("quality", "")))
        return eye_out(ident)

    @app.post(API + "/eyes/{ident}/focus")
    def focus(ident: str, _: dict = Depends(full), body: dict = Body()) -> dict[str, Any]:
        eye, mode = hub.eye(ident), body.get("mode")
        if mode == "find":
            eye.find_focus()
        elif mode == "auto":
            eye.set_focus(True)
        elif mode == "set":
            eye.set_focus(False, number(body.get("value"), int))
        else:
            raise Problem(400, "mode is auto, find or set.")
        return eye_out(ident)

    @app.get(API + "/eyes/{ident}/controls")
    def controls(ident: str, _: dict = Depends(signed_in)) -> list[dict[str, Any]]:
        return hub.eye(ident).controls()

    @app.post(API + "/eyes/{ident}/controls")
    def set_control(ident: str, _: dict = Depends(full), body: dict = Body()) -> list[dict[str, Any]]:
        eye = hub.eye(ident)
        eye.set_control(number(body.get("id"), int), number(body.get("value"), int))
        return eye.controls()

    @app.delete(API + "/eyes/{ident}/controls")
    def reset_controls(ident: str, _: dict = Depends(full)) -> list[dict[str, Any]]:
        eye = hub.eye(ident)
        eye.reset_controls()
        return eye.controls()

    @app.post(API + "/eyes/{ident}/phone")
    async def phone(ident: str, _: dict = Depends(full), body: dict = Body()) -> dict[str, Any]:
        eye = hub.eye(ident)
        if not hasattr(eye, "drive"):
            raise Problem(409, "This camera isn't a phone.")
        lens, zoom, torch = body.get("lens"), body.get("zoom"), body.get("torch")
        eye.drive(None if lens is None else str(lens), None if zoom is None else number(zoom, float), None if torch is None else bool(torch))
        return eye_out(ident)

    def number(value: Any, kind: type) -> Any:
        try:
            return kind(value)
        except (TypeError, ValueError, OverflowError):
            raise Problem(400, "That isn't a number.") from None

    @app.post(API + "/studios/{ident}/do")
    async def studio_do(ident: str, t: dict = Depends(full), body: dict = Body()) -> dict[str, bool]:
        hub.do(ident, str(body.get("action", "")), body.get("value"))
        return {"ok": True}

    @app.get(API + "/activity")
    async def activity(limit: int = 50, _: dict = Depends(signed_in)) -> list[dict[str, Any]]:
        return store.q("SELECT at,who,what FROM log ORDER BY id DESC LIMIT ?", min(max(limit, 1), 200))

    # --- sockets ---

    @app.websocket(API + "/events")
    async def events(ws: WebSocket) -> None:
        t = await open_socket(ws, "view")
        if not t:
            return
        bell = asyncio.Event()
        hub.listeners.add(bell)
        bell.set()

        async def tell() -> None:
            while True:
                try:
                    await asyncio.wait_for(bell.wait(), 2)  # levels and frame rates move without a bell
                except TimeoutError:
                    pass
                bell.clear()
                await ws.send_json({"type": "sources"} | hub.out())
                await asyncio.sleep(0.25)

        async def hear() -> None:
            while True:
                await ws.receive_text()

        try:
            with held(t) as gone:
                await race(tell(), hear(), gone.wait())
        finally:
            hub.listeners.discard(bell)

    async def race(*jobs: Any) -> None:
        tasks = [asyncio.create_task(j) for j in jobs]
        try:
            done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for x in done:
                x.exception()  # a dropped line is how these end
        finally:
            for x in tasks:
                x.cancel()

    async def greeting(ws: WebSocket) -> dict[str, Any] | None:
        try:
            m = json.loads(await asyncio.wait_for(ws.receive_text(), 10))
        except (WebSocketDisconnect, TimeoutError, ValueError, KeyError):
            m = None
        if not isinstance(m, dict) or m.get("type") != "hello":
            with contextlib.suppress(RuntimeError):
                await ws.close(4400)
            return None
        return m

    @app.websocket(API + "/phone")
    async def phone_socket(ws: WebSocket) -> None:
        t = await open_socket(ws, "full")
        hello = await greeting(ws) if t else None
        if t and hello:
            with held(t) as gone:
                await serve(hub.phone(hello), ws, hello, gone)

    @app.websocket(API + "/studio")
    async def studio_socket(ws: WebSocket) -> None:
        t = await open_socket(ws, "full")
        hello = await greeting(ws) if t else None
        if not t or not hello:
            return
        outbox: asyncio.Queue[dict[str, Any]] = asyncio.Queue()
        studio = Studio(f"mac-{t['id']}", str(hello.get("name") or t["name"])[:60], outbox.put_nowait)
        hub.studios[studio.id] = studio
        hub.changed()

        async def tell() -> None:
            while True:
                await ws.send_json(await outbox.get())

        async def hear() -> None:
            while True:
                m = json.loads(await ws.receive_text())
                if m.get("type") == "state" and isinstance(m.get("state"), dict) and len(json.dumps(m["state"])) < 20_000:
                    studio.state = m["state"]
                    hub.changed()

        try:
            with held(t) as gone:
                await race(tell(), hear(), gone.wait())
        finally:
            if hub.studios.get(studio.id) is studio:
                del hub.studios[studio.id]
            hub.changed()

    # --- agents, pages ---

    tools.mount(app, lambda headers: store.check(bearer(headers)))

    @app.get("/app", include_in_schema=False)
    async def to_app() -> RedirectResponse:
        return RedirectResponse("/app/")

    app.mount("/app/backdrops", StaticFiles(directory=ROOT / "backdrops", check_dir=False), name="backdrops")
    app.mount("/app", StaticFiles(directory=WEB / "app", html=True, check_dir=False), name="app")
    if (ROOT / "site" / "index.html").exists():
        app.mount("/", StaticFiles(directory=ROOT / "site", html=True), name="landing")
    else:

        @app.get("/", include_in_schema=False)
        async def home() -> RedirectResponse:
            return RedirectResponse("/app/")

    return app
