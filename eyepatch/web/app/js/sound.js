// The patched microphone: heard here, measured, and recorded with the picture.
import { API } from './api.js'

const RATE = 48000
export class Sound {
  constructor() { this.volume = 0; this.level = 0; this.onerror = () => {} }
  wake() { // browsers only allow sound after a click
    if (!this.ctx) {
      this.ctx = new (window.AudioContext || window.webkitAudioContext)({ sampleRate: RATE })
      this.in = this.ctx.createGain()
      this.out = this.ctx.createGain(); this.out.gain.value = this.volume
      this.record = this.ctx.createMediaStreamDestination()
      this.in.connect(this.out).connect(this.ctx.destination)
      this.in.connect(this.record)
    }
    if (this.ctx.state === 'suspended') this.ctx.resume()
  }
  hear(v) { this.volume = v; if (v) this.wake(); this.out?.gain.setTargetAtTime(v, this.ctx.currentTime, .03) }
  async patch(id, clean) {
    this.abort?.abort()
    this.id = id; this.level = 0
    if (!id) return
    const stop = this.abort = new AbortController()
    let wait = 600
    while (!stop.signal.aborted) {
      try {
        const r = await fetch(`${API}/ears/${id}/stream.pcm?clean=${clean ? 'rnnoise' : 'off'}`, { signal: stop.signal })
        if (!r.ok) throw new Error((await r.json().catch(() => ({}))).error || 'The microphone gave no sound.')
        const reader = r.body.getReader()
        let rest = new Uint8Array(0)
        this.at = 0
        for (;;) {
          const { done, value } = await reader.read()
          if (done) break
          wait = 600
          const all = new Uint8Array(rest.length + value.length); all.set(rest); all.set(value, rest.length)
          const n = all.length >> 1
          rest = all.slice(n * 2)
          if (n) this.play(new Int16Array(all.buffer.slice(0, n * 2)))
        }
      } catch (e) { if (stop.signal.aborted) return; this.level = 0; this.onerror(e.message) }
      await new Promise(r => setTimeout(r, wait = Math.min(wait * 1.7, 6000)))
    }
  }
  play(pcm) {
    let sum = 0
    for (let i = 0; i < pcm.length; i += 4) sum += pcm[i] * pcm[i]
    const db = 20 * Math.log10(Math.sqrt(sum / (pcm.length / 4)) / 32768 + 1e-6)
    this.level = Math.max(Math.min(1, Math.max(0, (db + 58) / 50)), this.level * .82)
    if (!this.ctx || this.ctx.state !== 'running') return
    const b = this.ctx.createBuffer(1, pcm.length, RATE), d = b.getChannelData(0), now = this.ctx.currentTime
    for (let i = 0; i < pcm.length; i++) d[i] = pcm[i] / 32768
    if (this.at < now + .02 || this.at > now + .5) this.at = now + .12 // start a little behind, and catch up after a gap
    const s = this.ctx.createBufferSource(); s.buffer = b; s.connect(this.in); s.start(this.at)
    this.at += b.duration
  }
}
Sound.prototype.shut = function (on) { this.wake(); this.in.gain.setTargetAtTime(on ? 0 : 1, this.ctx.currentTime, .03) } // nothing is heard or recorded behind the cover
