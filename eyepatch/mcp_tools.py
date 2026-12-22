"""MCP at /mcp: an agent can see what's there, look through a camera, tune it, and work the Mac app."""

from __future__ import annotations

import contextlib
import json
from contextvars import ContextVar
from typing import Any, AsyncIterator, Awaitable, Callable

from fastapi import FastAPI
from mcp.server.fastmcp import FastMCP, Image
from mcp.server.transport_security import TransportSecuritySettings
from starlette.datastructures import Headers
from starlette.responses import JSONResponse

from .hub import Hub
from .store import Problem, Store

HELP = """Eyepatch is the user's own camera hub. An "eye" is a camera and an "ear" is a microphone; they are chosen separately.
Start with `overview`. `look` turns a camera on for a moment and shows one picture: only look when the user asked for it.
`studio_do` works the Mac app during a call (hide, mute, scene, react). Nothing is ever stored on the hub."""


class Tools:
    def __init__(self, hub: Hub, store: Store):
        self.hub, self.store = hub, store
        self.one_picture: Callable[[str], Awaitable[bytes]]
        self.caller: ContextVar[dict[str, Any]] = ContextVar("caller")
        m = self.mcp = FastMCP("eyepatch", instructions=HELP, stateless_http=True, json_response=True,
                               transport_security=TransportSecuritySettings(enable_dns_rebinding_protection=False))
        m.settings.streamable_http_path = "/"

        def write(what: str) -> None:
            t = self.caller.get()
            if t["scope"] != "full":
                raise Problem(403, "This key can only watch and listen.")
            self.store.note(t["name"], what)

        def find(ref: str, kind: str = "eyes") -> Any:
            rows = self.hub.out()[kind]
            hits = [r for r in rows if r["id"] == ref] or [r for r in rows if r["name"].lower() == ref.lower()] or \
                   [r for r in rows if ref.lower() in r["name"].lower()]
            if len(hits) != 1:
                names = ", ".join(f"{r['name']} ({r['id']})" for r in rows)
                raise Problem(404, f"{'Nothing' if not hits else 'More than one thing'} matches “{ref}”. There is: {names or 'nothing yet'}.")
            return hits[0], (self.hub.eye if kind == "eyes" else self.hub.ear)(hits[0]["id"])

        @m.tool()
        def overview() -> str:
            """Every camera and microphone with its state, and the Mac apps that can be worked from here."""
            return json.dumps(self.hub.out(), ensure_ascii=False)

        @m.tool()
        async def look(eye: str) -> Image:
            """One picture from a camera, by id or name. The camera's light comes on for a few seconds."""
            row, _ = find(eye)
            self.store.note(self.caller.get()["name"], f"looked through {row['name']}")
            return Image(data=await self.one_picture(row["id"]), format="jpeg")

        @m.tool()
        def list_controls(eye: str) -> str:
            """The camera's own settings (exposure, white balance, gain…) with their ranges. Empty until it has been on once."""
            return json.dumps(find(eye)[1].controls(), ensure_ascii=False)

        @m.tool()
        def set_control(eye: str, control: str, value: int) -> str:
            """Changes one of the camera's own settings, by the id or name from list_controls."""
            row, e = find(eye)
            c = next((c for c in e.controls() if str(c["id"]) == control or c["name"].lower() == control.lower()), None)
            if not c:
                raise Problem(404, "The camera has no such control. See list_controls.")
            write(f"set {c['name']} to {value} on {row['name']}")
            e.set_control(c["id"], value)
            return f"{c['name']} is {value}. It was {c['value']}."

        @m.tool()
        def reset_controls(eye: str) -> str:
            """Puts every setting of the camera back to its default."""
            row, e = find(eye)
            write(f"reset the settings of {row['name']}")
            e.reset_controls()
            return "Every setting is back to its default."

        @m.tool()
        def set_quality(eye: str, quality: str) -> str:
            """Changes the picture size, for example 1080p. overview lists what each camera offers."""
            row, e = find(eye)
            e.set_quality(quality)
            write(f"set {row['name']} to {quality}")
            return f"{row['name']} is at {quality}."

        @m.tool()
        def focus(eye: str, mode: str, value: int | None = None) -> str:
            """mode: auto, set (with value), or find, which sweeps the lens for about 14 seconds and locks the sharpest point."""
            row, e = find(eye)
            if mode == "find":
                e.find_focus()
            elif mode in ("auto", "set"):
                e.set_focus(mode == "auto", value)
            else:
                raise Problem(400, "mode is auto, set or find.")
            write(f"focus {mode} on {row['name']}")
            return "Looking for the sharpest point; it takes about 14 seconds." if mode == "find" else "Done."

        @m.tool()
        def phone_control(eye: str, lens: str | None = None, zoom: float | None = None, torch: bool | None = None) -> str:
            """Switches a connected phone's lens (ids are in overview), zoom or torch."""
            row, e = find(eye)
            if not hasattr(e, "drive"):
                raise Problem(409, "This camera isn't a phone.")
            e.drive(lens, zoom, torch)
            write(f"worked the phone {row['name']}")
            return "Told the phone."

        @m.tool()
        def rename_source(source: str, name: str, kind: str = "eye") -> str:
            """Gives a camera (kind eye) or microphone (kind ear) a name of its own. An empty name puts the original back."""
            row, _ = find(source, "ears" if kind == "ear" else "eyes")
            write(f"named {row['name']} “{name}”")
            self.store.rename(row["id"], name, None)
            self.hub.changed()
            return "Done."

        @m.tool()
        def studio_do(action: str, value: str | bool | None = None, studio: str = "any") -> str:
            """Works the Mac app: scene (value: its name), hide, mute, record (value true/false, or leave out to switch), snapshot,
            react (value: confetti, hearts…), eye or ear (value: a source id)."""
            write(f"told the Mac: {action}" + (f" {value}" if value is not None else ""))
            self.hub.do(studio, action, value)
            return "Told the Mac."

        @m.tool()
        def recent_activity(limit: int = 30) -> str:
            """What was changed lately, and by whom."""
            return json.dumps(self.store.q("SELECT at,who,what FROM log ORDER BY id DESC LIMIT ?", min(max(limit, 1), 200)), ensure_ascii=False)

    @contextlib.asynccontextmanager
    async def running(self) -> AsyncIterator[None]:
        async with self.mcp.session_manager.run():
            yield

    def mount(self, app: FastAPI, check: Callable[[Headers], dict[str, Any] | None]) -> None:
        inner = self.mcp.streamable_http_app()

        async def guarded(scope: Any, receive: Any, send: Any) -> None:
            if scope["type"] != "http":
                return
            t = check(Headers(scope=scope))
            if not t:
                return await JSONResponse({"error": "Send a device key: Authorization: Bearer epk_…"}, 401)(scope, receive, send)
            token = self.caller.set(t)
            try:
                await inner(scope, receive, send)
            finally:
                self.caller.reset(token)

        app.mount("/mcp", guarded)
