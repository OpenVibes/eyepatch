"""eyepatch serve | demo | pair | create-key | reset-password"""

from __future__ import annotations

import argparse
import getpass
import sys
import tempfile
from pathlib import Path

from .config import Config
from .store import KINDS, SCOPES, Problem, Store


def run(config: Config) -> None:
    import uvicorn

    from .app import create_app

    uvicorn.run(create_app(config), host=config.host, port=config.port, log_level="warning", timeout_graceful_shutdown=3, ws_max_size=8 << 20)


def main() -> None:
    p = argparse.ArgumentParser(prog="eyepatch", description="Patch any camera into any call.")
    sub = p.add_subparsers(dest="do", required=True)
    sub.add_parser("serve", help="run the hub")
    d = sub.add_parser("demo", help="a throwaway hub with made-up cameras")
    d.add_argument("--port", type=int, default=8971)
    d.add_argument("--host", default="127.0.0.1")
    k = sub.add_parser("create-key", help="a key for a device, without the web app")
    k.add_argument("--name", required=True)
    k.add_argument("--kind", choices=KINDS, default="other")
    k.add_argument("--scope", choices=SCOPES, default="full")
    r = sub.add_parser("reset-password", help="a new password for the account")
    r.add_argument("--email", required=True)
    a = p.parse_args()
    config = Config()
    try:
        if a.do == "serve":
            run(config)
        elif a.do == "demo":
            with tempfile.TemporaryDirectory() as folder:
                config = Config(host=a.host, port=a.port, data=Path(folder), name="Demo studio", demo=True)
                store = Store(config.data)
                store.register("demo@example.com", "demo-password-1", "Sam")
                store.db.close()
                print(f"http://{a.host}:{a.port}/app/   demo@example.com / demo-password-1", flush=True)
                run(config)
        elif a.do == "create-key":
            print(Store(config.data).issue("key", a.name, a.kind, a.scope)[0])
        elif a.do == "reset-password":
            store = Store(config.data)
            found = store.q("SELECT id FROM users WHERE email=?", a.email.strip().lower())
            if not found:
                sys.exit("There is no account with this email.")
            store.set_password(found[0]["id"], getpass.getpass("New password: "))
            print("Done. Every browser has to sign in again.")
    except Problem as e:
        sys.exit(e.message)


if __name__ == "__main__":
    main()
