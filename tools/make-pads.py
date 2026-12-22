"""Makes the Mac app's sound pads out of nothing but numbers.  uv run --with numpy tools/make-pads.py  (needs afconvert)"""
import subprocess, tempfile, wave
from pathlib import Path
import numpy as np

R, rng = 48000, np.random.default_rng(7)
out = Path(__file__).resolve().parent.parent / "macos/App/Resources"
t = lambda s: np.arange(int(s * R)) / R

def band(x, lo, hi):
    f = np.fft.rfftfreq(len(x), 1 / R); X = np.fft.rfft(x)
    return np.fft.irfft(X * (1 / (1 + (lo / np.maximum(f, 1)) ** 4)) * (1 / (1 + (f / hi) ** 4)), len(x))
def put(x, y, at):
    i = int(at * R); n = min(len(y), len(x) - i); x[i:i + n] += y[:n]
def room(x, s=.5, wet=.18):
    n = t(s); ir = rng.standard_normal(len(n)) * np.exp(-n * 7 / s) * wet / 12
    ir[0] = 1; N = len(x) + len(ir)
    return np.fft.irfft(np.fft.rfft(x, N) * np.fft.rfft(ir, N), N)

def drum(f, s=.35, g=1): n = t(s); return g * np.sin(2 * np.pi * (f * n + f * .9 * (1 - np.exp(-n * 30)) / 30)) * np.exp(-n * 13) + g * .25 * band(rng.standard_normal(len(n)), 900, 6000) * np.exp(-n * 60)
def cymbal(s=1.6): n = t(s); return band(rng.standard_normal(len(n)), 5200, 15000) * np.exp(-n * 3.4) + .2 * sum(np.sin(2 * np.pi * f * n) for f in (4133, 5911, 7237, 8819)) * np.exp(-n * 4) / 4
def rimshot():
    x = np.zeros(int(2.2 * R)); put(x, drum(190), 0); put(x, drum(150), .17); put(x, drum(95, .5, 1.1), .52); put(x, cymbal() * .8, .53); return room(x)
def applause():
    x = np.zeros(int(4.2 * R))
    for _ in range(46):
        f, at, gap, g = rng.uniform(900, 2300), rng.uniform(0, .5), rng.uniform(.19, .31), rng.uniform(.25, 1)
        while at < 3.9:
            n = t(.03); put(x, g * band(rng.standard_normal(len(n)), f * .6, f * 2.2) * np.exp(-n * rng.uniform(140, 260)), at); at += gap * rng.uniform(.88, 1.12)
    n = np.arange(len(x)) / R
    return room(x * np.minimum(1, n / .35) * np.clip((4.1 - n) / 1.5, 0, 1), .9, .5)
def ding(): n = t(2.2); return sum(g * np.sin(2 * np.pi * 1318.5 * k * n) * np.exp(-n * d) for k, g, d in ((1, 1, 2.6), (2.756, .45, 4.5), (5.404, .22, 8), (8.93, .1, 14)))
def horn():
    x = np.zeros(int(1.7 * R))
    for at, s in ((0, .16), (.21, .16), (.42, .95)):
        n = t(s); f = 466 * (1 - .1 * np.exp(-n * 40)); p = 2 * np.pi * np.cumsum(f) / R
        y = sum(np.sin(p * k * r) / k ** .7 for k in range(1, 14) for r in (1, 1.0062, 1.189)); put(x, band(np.tanh(y * .8), 350, 5200) * np.minimum(1, n / .008) * np.minimum(1, (s - n) / .05), at)
    return room(x, .4, .3)
def whoosh():
    n = t(.95); x = rng.standard_normal(len(n)); y = np.zeros_like(x)
    for f in np.geomspace(300, 6500, 14): c = .5 + .22 * np.log(f / 1400) / 1.5; y += band(x, f * .75, f * 1.3) * np.exp(-((n - c * .95) / .13) ** 2)
    return y
def sad():
    x = np.zeros(int(3.1 * R))
    for at, f, s in ((0, 293.7, .5), (.52, 277.2, .5), (1.04, 261.6, .5), (1.56, 246.9, 1.45)):
        n = t(s); v = 1 + (.018 * np.sin(2 * np.pi * 5.6 * n) * np.clip(n * 3, 0, 1) if s > 1 else 0); p = 2 * np.pi * np.cumsum(f * v * (1 - .05 * np.exp(-n * 25))) / R
        w = .62 + .38 * np.sin(2 * np.pi * (3.4 if s > 1 else 2) * n - 1.4); y = sum(np.sin(p * k) / k * np.exp(-((k - 1) * (1.15 - w)) * .55) for k in range(1, 16))
        put(x, y * np.minimum(1, n / .03) * np.minimum(1, (s - n) / .07), at)
    return room(x, .5, .3)

for f in (rimshot, applause, ding, horn, whoosh, sad):
    x = f(); x = x / np.max(np.abs(x)) * .8; x[-480:] *= np.linspace(1, 0, 480)
    with tempfile.NamedTemporaryFile(suffix=".wav") as w:
        with wave.open(w.name, "wb") as o: o.setnchannels(1); o.setsampwidth(2); o.setframerate(R); o.writeframes((x * 32767).astype("<i2").tobytes())
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "96000", w.name, str(out / f"pad-{f.__name__}.m4a")], check=True)
    print(f.__name__, f"{len(x) / R:.1f} s", f"{20 * np.log10(np.sqrt(np.mean(x ** 2))):.0f} dB")
