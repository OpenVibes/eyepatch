"""Every size of the icon from icon.svg.  Needs Pillow and Playwright with Chrome:  python brand/make-brand.py"""

import base64
import io
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter
from playwright.sync_api import sync_playwright

HERE = Path(__file__).parent
ROOT = HERE.parent
SVG = (HERE / "icon.svg").read_text()
GLYPH = (HERE / "glyph.svg").read_text()


def main() -> None:
    with sync_playwright() as p:
        b = p.chromium.launch(channel="chrome")

        def draw(svg: str, size: int) -> Image.Image:
            page = b.new_page(viewport={"width": size, "height": size})
            page.set_content(f'<body style="margin:0;background:transparent"><img style="width:{size}px;height:{size}px;display:block" '
                             f'src="data:image/svg+xml;base64,{base64.b64encode(svg.encode()).decode()}">')
            page.wait_for_timeout(120)
            im = Image.open(io.BytesIO(page.screenshot(omit_background=True))).convert("RGBA")
            page.close()
            return im

        full = draw(SVG, 1024)
        glyph = draw(GLYPH, 768)
        # Android draws the icon on 108 units and shows the middle 72: the tile's colour runs on, the face sits inside.
        tile = SVG[SVG.index('<rect id="tile"') : SVG.index("<g id=\"face\"")]
        defs = SVG[: SVG.index('<rect id="tile"')]
        face = SVG[SVG.index('<g id="face"') :]
        back = draw(defs + tile + "</svg>", 432)
        front = draw(defs + '<g transform="translate(171 171) scale(.666)">' + face.replace("</svg>", "</g></svg>"), 432)
        b.close()

    def rounded(im: Image.Image, radius: float) -> Image.Image:
        s = im.width
        mask = Image.new("L", (s * 4, s * 4))
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, s * 4 - 1, s * 4 - 1), radius * s * 4, fill=255)
        out = im.copy()
        out.putalpha(mask.resize((s, s), Image.Resampling.LANCZOS))
        return out

    small = lambda im, s: im.resize((s, s), Image.Resampling.LANCZOS)  # noqa: E731
    full.convert("RGB").save(HERE / "icon-1024.png", optimize=True)

    # The Mac's icon sits inside its canvas with a shadow under it.
    body = rounded(small(full, 824), 0.2237)
    mac = Image.new("RGBA", (1024, 1024))
    shadow = Image.new("RGBA", (1024, 1024))
    shadow.paste((0, 0, 0, 90), (100, 112), body.getchannel("A"))
    mac.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(14)))
    mac.alpha_composite(body, (100, 100))
    iconset = ROOT / "macos/App/Assets.xcassets/AppIcon.appiconset"
    iconset.mkdir(parents=True, exist_ok=True)
    images = []
    for pt in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            name = f"icon-{pt}@{scale}x.png"
            small(mac, pt * scale).save(iconset / name, optimize=True)
            images.append({"idiom": "mac", "size": f"{pt}x{pt}", "scale": f"{scale}x", "filename": name})
    (iconset / "Contents.json").write_text(json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=1))
    (iconset.parent / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}))
    menu = iconset.parent / "Glyph.imageset"
    menu.mkdir(exist_ok=True)
    for scale in (1, 2, 3):
        small(glyph, 18 * scale).save(menu / f"glyph@{scale}x.png")
    (menu / "Contents.json").write_text(json.dumps({"images": [{"idiom": "universal", "scale": f"{s}x", "filename": f"glyph@{s}x.png"} for s in (1, 2, 3)],
                                                     "info": {"author": "xcode", "version": 1}, "properties": {"template-rendering-intent": "template"}}))

    for folder in (ROOT / "eyepatch/web/app", ROOT / "site/assets"):
        folder.mkdir(parents=True, exist_ok=True)
        for s in (192, 512):
            rounded(small(full, s), 0.2237).save(folder / f"icon-{s}.png", optimize=True)
        small(full, 180).convert("RGB").save(folder / "apple-touch-icon.png", optimize=True)
        round_tile = SVG.replace('<rect id="tile" width="1024" height="1024" fill="url(#skin)"/>',
                                 '<clipPath id="c"><rect width="1024" height="1024" rx="229"/></clipPath><g clip-path="url(#c)"><rect width="1024" height="1024" fill="url(#skin)"/>')
        (folder / "icon.svg").write_text(round_tile.replace("</svg>", "</g></svg>"))

    res = ROOT / "android/app/src/main/res"
    for folder, s in (("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)):
        d = res / f"mipmap-{folder}"
        d.mkdir(parents=True, exist_ok=True)
        small(back, int(108 * s)).convert("RGB").save(d / "ic_back.png", optimize=True)
        small(front, int(108 * s)).save(d / "ic_front.png", optimize=True)
        rounded(small(full, int(48 * s)), 0.2237).save(d / "ic_launcher.png", optimize=True)
        g = res / f"drawable-{folder}"
        g.mkdir(exist_ok=True)
        white = Image.new("RGBA", glyph.size, "white")
        white.putalpha(glyph.getchannel("A"))
        small(white, int(24 * s)).save(g / "ic_stat.png", optimize=True)
    any_dpi = res / "mipmap-anydpi-v26"
    any_dpi.mkdir(exist_ok=True)
    (any_dpi / "ic_launcher.xml").write_text('<?xml version="1.0" encoding="utf-8"?>\n<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
                                             '    <background android:drawable="@mipmap/ic_back" />\n    <foreground android:drawable="@mipmap/ic_front" />\n</adaptive-icon>\n')
    # a sheet to look at
    sheet = Image.new("RGB", (1500, 520), "#8b8f96")
    sheet.paste(small(mac, 480), (20, 20), small(mac, 480))
    a = back.convert("RGBA")
    a.alpha_composite(front)
    a = a.crop((72, 72, 360, 360))
    m = Image.new("L", (1152, 1152))
    ImageDraw.Draw(m).ellipse((0, 0, 1151, 1151), fill=255)
    sheet.paste(a, (540, 116), m.resize((288, 288), Image.Resampling.LANCZOS))
    for i, s in enumerate((192, 72, 36, 18)):
        g = small(glyph, s)
        sheet.paste("black", (880 + [0, 220, 320, 380][i], 160), g.getchannel("A"))
    sheet.save(HERE / ".sheet.png")


main()
