"""Makes backdrops/*.jpg, their thumbnails and backdrops/backdrops.json.

    python tools/backdrops/make.py <folder with rooms/, art/, space/> [name ...]

Rooms are views into Poly Haven's 360° photographs, paintings come from The Met's open collection, space from NASA.
The drawn ones come from drawn.html. Needs ffmpeg, Pillow and Playwright with Chrome."""

import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image, ImageEnhance

HERE = Path(__file__).parent
OUT = HERE.parents[1] / "backdrops"
W, H = 1920, 1080
HAVEN, MET, NASA, OWN = "Poly Haven", "The Metropolitan Museum of Art", "NASA", "Eyepatch"

# id: title, source, yaw, pitch, horizontal field of view, brightness
ROOMS = {
    "green-room": ("Green room", "photo_studio_loft_hall", -55, 0, 75, 1.0),
    "big-window": ("Big window", "brown_photostudio_02", 45, 0, 75, 1.0),
    "reading-room": ("Reading room", "reading_room", 75, 0, 75, 1.0),
    "yellow-sofa": ("Yellow sofa", "colorful_studio", 0, 0, 75, 1.0),
    "cafe": ("Corner café", "comfy_cafe", 26, 0, 75, 1.0),
    "glass-house": ("Glass house", "glasshouse_interior", 30, 0, 75, 1.0),
    "artist": ("Painter's window", "artist_workshop", -10, 0, 75, 1.0),
    "mantelpiece": ("Mantelpiece", "lythwood_room", 112, 2, 70, 1.05),
    "fireside": ("Fireside", "fireplace", 15, -14, 80, 1.9),
    "garden": ("Garden", "veranda", 14, 2, 72, 0.96),
    "laboratory": ("Old laboratory", "vintage_measuring_lab", 0, 0, 75, 1.0),
    "tv-studio": ("TV studio", "tv_studio", -22, -1, 75, 1.0),
    "neon": ("Neon tubes", "neon_photostudio", 0, 0, 75, 1.0),
    "moon-set": ("Moon set", "moon_lab", 40, -9, 75, 1.0),
}
# id: title, file, by, vertical place of the crop (0 top, 1 bottom)
ART = {
    "great-wave": ("The Great Wave", "DP130155", "Katsushika Hokusai", 0.45),
    "irises": ("Irises at Yatsuhashi", "DT231", "Ogata Kōrin", 0.5),
    "wheat-field": ("Wheat Field with Cypresses", "DP-42549-001", "Vincent van Gogh", 0.35),
    "rocky-mountains": ("The Rocky Mountains", "DT82", "Albert Bierstadt", 0.3),
    "oxbow": ("The Oxbow", "DP-12550-001", "Thomas Cole", 0.5),
}
SPACE = {"carina": ("Cosmic cliffs", "carina_nebula", "NASA, ESA, CSA, STScI", 0.5)}
DRAWN = {"harbour": "Night harbour", "hills": "Paper hills", "sunburst": "Sunburst", "patch": "The big patch", "terrazzo": "Terrazzo",
         "blueprint": "Lens blueprint", "roll-ink": "Paper roll, ink", "roll-bone": "Paper roll, bone", "roll-wine": "Paper roll, wine",
         "roll-sea": "Paper roll, sea glass"}


def crop(im: Image.Image, at: float) -> Image.Image:
    w, h = im.size
    if w > 2500:  # a photographed canvas: leave its edges out
        im = im.crop((int(w * 0.035), int(h * 0.035), int(w * 0.965), int(h * 0.965)))
        w, h = im.size
    if w * 9 > h * 16:
        x = (w - h * 16 // 9) // 2
        return im.crop((x, 0, x + h * 16 // 9, h))
    ch = w * 9 // 16
    y = int((h - ch) * at)
    return im.crop((0, y, w, y + ch))


def save(name: str, im: Image.Image) -> None:
    im = im.convert("RGB").resize((W, H), Image.Resampling.LANCZOS)
    im.save(OUT / f"{name}.jpg", quality=84, optimize=True, progressive=True)
    im.resize((384, 216), Image.Resampling.LANCZOS).save(OUT / "thumbs" / f"{name}.webp", quality=78)


def room(name: str, src: Path) -> None:
    _, file, yaw, pitch, fov, light = ROOMS[name]
    png = OUT / f".{name}.png"
    vfov = fov * 0.61
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src / "rooms" / f"{file}.jpg", "-vf",
                    f"v360=e:flat:h_fov={fov}:v_fov={vfov}:yaw={yaw}:pitch={pitch}:w={W}:h={H}:interp=lanczos", "-frames:v", "1", png], check=True)
    save(name, ImageEnhance.Brightness(Image.open(png)).enhance(light))
    png.unlink()


def main() -> None:
    src, only = Path(sys.argv[1]), set(sys.argv[2:])
    (OUT / "thumbs").mkdir(parents=True, exist_ok=True)
    want = lambda n: not only or n in only  # noqa: E731
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(lambda n: room(n, src), filter(want, ROOMS)))
    for table, folder in ((ART, "art"), (SPACE, "space")):
        for name, (_, file, _, at) in table.items():
            if want(name):
                save(name, crop(Image.open(src / folder / f"{file}.jpg"), at))
    if any(map(want, DRAWN)):
        from playwright.sync_api import sync_playwright

        with sync_playwright() as p:
            b = p.chromium.launch(channel="chrome")
            page = b.new_page(viewport={"width": W, "height": H})
            for name in filter(want, DRAWN):
                page.goto("about:blank")
                page.goto(f"{(HERE / 'drawn.html').as_uri()}#{name}")
                page.wait_for_function("document.title==='done'")
                page.screenshot(path=OUT / f".{name}.png")
                save(name, Image.open(OUT / f".{name}.png"))
                (OUT / f".{name}.png").unlink()
            b.close()
    rows = [{"id": n, "title": t[0], "group": "Rooms", "by": HAVEN, "license": "CC0", "source": f"https://polyhaven.com/a/{t[1]}"} for n, t in ROOMS.items()]
    rows += [{"id": n, "title": t, "group": "Drawn", "by": OWN, "license": "MIT", "source": ""} for n, t in DRAWN.items()]
    rows += [{"id": n, "title": t[0], "group": "Paintings", "by": f"{t[2]}, {MET}", "license": "CC0", "source": "https://www.metmuseum.org/art/collection"} for n, t in ART.items()]
    rows += [{"id": n, "title": t[0], "group": "Space", "by": t[2], "license": "Public domain", "source": "https://images.nasa.gov"} for n, t in SPACE.items()]
    (OUT / "backdrops.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1) + "\n")
    print(len(rows), "backdrops,", sum(f.stat().st_size for f in OUT.glob("*.jpg")) // 1000, "KB")


main()
