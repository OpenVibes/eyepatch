"""Writes the Mac app's copy of the effects shader from the web app's, so both draw the same thing.

    python3 tools/metal.py        after changing EFFECT in eyepatch/web/app/js/effects.js
"""
import re
from pathlib import Path

root = Path(__file__).resolve().parent.parent
glsl = re.search(r"export const EFFECT = `(.*?)`", (root / "eyepatch/web/app/js/effects.js").read_text(), re.S)[1]
body = glsl[glsl.index("float L(vec3 c)"):]
for a, b in [(r"void main\(\)\{", "float4 go(){"), (r"\bo = (vec4\(.*?\));", r"return \1;"), (r"\batan\(", "atan2("),
             (r"\bvec([234])\b", r"float\1"), (r"\bmat2\b", "float2x2")]:
    body = re.sub(a, b, body)
out = f"""// Written by tools/metal.py from eyepatch/web/app/js/effects.js. Change it there.
#define mod(a, b) ((a) - (b) * floor((a) / (b)))
#define T(x) src.sample(smp, over(x)).rgb
struct Effect {{
texture2d<float> src; sampler smp; float2 uv, size; float time, k; int fx, air;
float2 over(float2 x) {{ x = clamp(x, .0005, .9995); return float2(x.x, 1. - x.y); }}
{body.strip()}
}};
#undef T
#undef mod
"""
(root / "macos/App/Resources/effect.metal.txt").write_text(out)
print("wrote macos/App/Resources/effect.metal.txt,", len(out), "characters")
