"""Settings, all from the environment, all optional."""

import os
import socket
from dataclasses import dataclass, field
from pathlib import Path


def _env(name: str, default: str = "") -> str:
    return os.environ.get(f"EYEPATCH_{name}", default).strip()


@dataclass
class Config:
    host: str = field(default_factory=lambda: _env("HOST", "0.0.0.0"))
    port: int = field(default_factory=lambda: int(_env("PORT", "8970")))
    data: Path = field(default_factory=lambda: Path(_env("DATA", "./data")))
    name: str = field(default_factory=lambda: _env("NAME") or socket.gethostname().split(".")[0])
    url: str = field(default_factory=lambda: _env("PUBLIC_URL").rstrip("/"))
    cameras: str = field(default_factory=lambda: _env("CAMERAS", "auto"))      # auto | off | device paths, comma separated
    sound: str = field(default_factory=lambda: _env("SOUND", "auto"))          # auto | off
    registration: str = field(default_factory=lambda: _env("REGISTRATION", "closed"))
    demo: bool = False
