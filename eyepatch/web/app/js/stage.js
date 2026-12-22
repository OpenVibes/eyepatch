// The picture in the middle: takes camera pictures, runs them through the shaders, and can be recorded.
import { pictures } from './api.js'
import { VERTEX, BLUR, FRAME, EFFECT, EFFECTS, AIR, LOOKS } from './effects.js'

export const FRESH = { look: 'natural', light: 0, contrast: 0, warmth: 0, colour: 0, vignette: 0, effect: 'none', strength: 1, air: 'none', zoom: 1, panX: 0, panY: 0, turn: 0, mirror: false,
  back: 'none', blur: .5, picture: '', fill: '#5B1020' }

export class Stage {
  constructor(canvas) {
    this.canvas = canvas
    this.set = { ...FRESH }
    this.live = false
    this.size = [1280, 720]
    this.frames = 0
    this.onlive = this.onerror = this.onframe = () => {}
    const g = this.g = canvas.getContext('webgl2', { alpha: false, antialias: false, preserveDrawingBuffer: true })
    if (!g) return
    const buf = g.createBuffer()
    g.bindBuffer(g.ARRAY_BUFFER, buf)
    g.bufferData(g.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), g.STATIC_DRAW)
    this.progs = Object.fromEntries(Object.entries({ blur: BLUR, frame: FRAME, effect: EFFECT }).map(([k, f]) => [k, this.program(f)]))
    this.tex = { cam: this.texture(), mask: this.texture(), back: this.texture(), cover: this.texture() }
    g.pixelStorei(g.UNPACK_ALIGNMENT, 1)
    this.blank(this.tex.mask); this.blank(this.tex.back); this.blank(this.tex.cover)
    this.load('backdrops/patch.jpg', this.tex.cover)
    this.a = this.target(320, 180); this.b = this.target(320, 180); this.mid = this.target(1280, 720)
    this.began = performance.now()
    const tick = () => { this.draw(); requestAnimationFrame(tick) }
    requestAnimationFrame(tick)
  }
  program(fragment) {
    const g = this.g, p = g.createProgram()
    for (const [type, src] of [[g.VERTEX_SHADER, VERTEX], [g.FRAGMENT_SHADER, fragment]]) {
      const s = g.createShader(type)
      g.shaderSource(s, src); g.compileShader(s)
      if (!g.getShaderParameter(s, g.COMPILE_STATUS)) throw new Error(g.getShaderInfoLog(s))
      g.attachShader(p, s)
    }
    g.bindAttribLocation(p, 0, 'p'); g.linkProgram(p)
    const at = {}
    for (let i = 0; i < g.getProgramParameter(p, g.ACTIVE_UNIFORMS); i++) { const { name } = g.getActiveUniform(p, i); at[name] = g.getUniformLocation(p, name) }
    return { p, at }
  }
  texture() {
    const g = this.g, t = g.createTexture()
    g.bindTexture(g.TEXTURE_2D, t)
    for (const k of ['MIN', 'MAG']) g.texParameteri(g.TEXTURE_2D, g[`TEXTURE_${k}_FILTER`], g.LINEAR)
    for (const k of ['S', 'T']) g.texParameteri(g.TEXTURE_2D, g[`TEXTURE_WRAP_${k}`], g.CLAMP_TO_EDGE)
    return t
  }
  blank(t) { const g = this.g; g.bindTexture(g.TEXTURE_2D, t); g.texImage2D(g.TEXTURE_2D, 0, g.RGBA, 1, 1, 0, g.RGBA, g.UNSIGNED_BYTE, new Uint8Array([91, 16, 32, 255])) }
  target(w, h) {
    const g = this.g, t = this.texture(), f = g.createFramebuffer()
    g.texImage2D(g.TEXTURE_2D, 0, g.RGBA, w, h, 0, g.RGBA, g.UNSIGNED_BYTE, null)
    g.bindFramebuffer(g.FRAMEBUFFER, f); g.framebufferTexture2D(g.FRAMEBUFFER, g.COLOR_ATTACHMENT0, g.TEXTURE_2D, t, 0)
    return { t, f, w, h }
  }

  // --- where the pictures come from ---

  async patch(id) {
    this.stop()
    this.id = id
    if (!id) return
    const stop = this.abort = new AbortController()
    let busy = false, wait = 600
    while (!stop.signal.aborted) {
      try {
        await pictures(id, stop.signal, async blob => {
          this.lastBlob = blob
          if (busy) return
          busy = true
          try {
            const bmp = await createImageBitmap(blob)
            if (!stop.signal.aborted) this.take(bmp)
            bmp.close()
            wait = 600
          } catch { /* half a picture: the next one is on its way */ }
          busy = false
        })
      } catch (e) {
        if (stop.signal.aborted) return
        this.live = false
        this.onerror(e.message)
      }
      await new Promise(r => setTimeout(r, wait = Math.min(wait * 1.7, 6000)))
    }
  }
  stop() { this.abort?.abort(); this.abort = null; this.live = false; this.fresh = false; this.id = null }
  take(bmp) {
    const g = this.g
    if (!g) return
    this.size = [bmp.width, bmp.height]
    g.bindTexture(g.TEXTURE_2D, this.tex.cam)
    g.texImage2D(g.TEXTURE_2D, 0, g.RGBA, g.RGBA, g.UNSIGNED_BYTE, bmp)
    this.frames++
    if (!this.live) { this.live = true; this.onlive() }
    this.onframe(bmp)
  }
  mask(data, w, h) {
    const g = this.g
    g.bindTexture(g.TEXTURE_2D, this.tex.mask)
    g.texImage2D(g.TEXTURE_2D, 0, g.R8, w, h, 0, g.RED, g.UNSIGNED_BYTE, data)
    this.masked = true
  }
  async picture(url) {
    if (this.backUrl === url) return
    this.backUrl = url
    this.backSize = await this.load(url, this.tex.back, () => this.backUrl === url) || this.backSize
  }
  async load(url, texture, still = () => true) {
    const im = new Image(), g = this.g
    im.src = url
    await im.decode()
    if (!still()) return
    g.bindTexture(g.TEXTURE_2D, texture)
    g.texImage2D(g.TEXTURE_2D, 0, g.RGBA, g.RGBA, g.UNSIGNED_BYTE, im)
    return [im.naturalWidth, im.naturalHeight]
  }

  // --- drawing ---

  use({ p, at }, out, textures, values) {
    const g = this.g
    g.useProgram(p)
    g.bindFramebuffer(g.FRAMEBUFFER, out ? out.f : null)
    g.viewport(0, 0, out ? out.w : this.canvas.width, out ? out.h : this.canvas.height)
    let i = 0
    for (const [name, t] of Object.entries(textures)) { if (!at[name]) continue; g.activeTexture(g.TEXTURE0 + i); g.bindTexture(g.TEXTURE_2D, t); g.uniform1i(at[name], i++) }
    for (const [name, v] of Object.entries(values)) { if (at[name]) Array.isArray(v) ? g[`uniform${v.length}f`](at[name], ...v) : g.uniform1f(at[name], v) }
    return at
  }
  go() { const g = this.g; g.enableVertexAttribArray(0); g.vertexAttribPointer(0, 2, g.FLOAT, false, 0, 0); g.drawArrays(g.TRIANGLES, 0, 3) }
  draw() {
    const g = this.g
    let s = this.set
    if (!g || !this.live) return
    const W = Math.max(this.size[0], this.size[1]) >= 1600 ? 1920 : 1280, H = W * 9 / 16
    if (this.canvas.width !== W) { this.canvas.width = W; this.canvas.height = H; this.mid = this.target(W, H) }
    if (this.covered) s = FRESH
    const mode = this.covered ? 5 : !this.masked ? 0 : ({ blur: 1, picture: this.backSize ? 2 : 0, colour: 3, grey: 4 })[s.back] || 0
    if (mode === 1) { // the room behind, out of focus
      let from = this.tex.cam
      const r = .4 + s.blur * 1.9
      for (let i = 0; i < 4; i++) {
        this.use(this.progs.blur, this.a, { src: from }, { step1: [r * (1 + i * .6) / 320, 0] }); this.go()
        this.use(this.progs.blur, this.b, { src: this.a.t }, { step1: [0, r * (1 + i * .6) / 180] }); this.go()
        from = this.b.t
      }
    }
    this.paint(s, this.mid, null, mode)
  }
  paint(s, mid, out, mode = 0) {
    const g = this.g, W = mid.w, H = mid.h, small = out ? [out.w * 3, out.h * 3] : [W, H]
    const look = LOOKS.find(l => l[0] === s.look)?.[2] || {}, sum = k => (look[k] || 0) + s[k]
    const c = [1, 3, 5].map(i => parseInt(s.fill.slice(i, i + 2), 16) / 255)
    let at = this.use(this.progs.frame, mid, { cam: this.tex.cam, soft: this.b.t, mask: this.tex.mask, back: mode === 5 ? this.tex.cover : this.tex.back }, {
      camSize: this.size, outSize: [W, H], backSize: this.backSize || [16, 9], pan: [s.panX, s.panY], zoom: s.zoom, turn: s.turn, flip: +s.mirror, colour: c,
      light: sum('light'), contrast: sum('contrast'), warmth: sum('warmth'), sat: sum('colour'), vignette: s.vignette })
    g.uniform1i(at.mode, mode); this.go()
    at = this.use(this.progs.effect, out, { src: mid.t }, { size: small, time: (performance.now() - this.began) / 1000, k: s.strength })
    g.uniform1i(at.fx, FX[s.effect] || 0); g.uniform1i(at.air, Math.max(0, AIR.findIndex(a => a[0] === s.air))); this.go()
  }
  // One effect or look on a small tile, from the picture as it is right now.
  sample(ctx, change) {
    const g = this.g, w = 192, h = 108
    if (!g || !this.live) return
    this.tiny ||= this.target(w, h); this.tinyMid ||= this.target(w * 2, h * 2); this.bytes ||= new Uint8ClampedArray(w * h * 4)
    this.paint({ ...this.set, back: 'none', ...change }, this.tinyMid, this.tiny)
    g.bindFramebuffer(g.FRAMEBUFFER, this.tiny.f)
    g.readPixels(0, 0, w, h, g.RGBA, g.UNSIGNED_BYTE, new Uint8Array(this.bytes.buffer))
    const im = ctx.createImageData(w, h)
    for (let y = 0; y < h; y++) im.data.set(this.bytes.subarray((h - 1 - y) * w * 4, (h - y) * w * 4), y * w * 4)
    ctx.putImageData(im, 0, 0)
  }
  snapshot() { return new Promise(r => this.canvas.toBlob(r, 'image/jpeg', .94)) }
}

// The numbers the shader knows the effects by.
const FX = Object.fromEntries(['none', 'cartoon', 'sketch', 'halftone', 'pixel', 'film', 'vhs', 'crt', 'glitch', 'neon', 'thermal', 'night', 'dream', 'prism', 'bulge', 'mirror', 'kaleido', 'ripple', 'duotone'].map((n, i) => [n, i]))
if (EFFECTS.some(e => !(e[0] in FX))) console.error('an effect has no shader')
