// The patch bay: cameras and microphones as jacks, and two cables to the picture. Click a jack or carry the plug over.
import { el, esc, still, $ } from './ui.js'
import { API } from './api.js'

const NS = 'http://www.w3.org/2000/svg'

export class Bay {
  constructor({ eyes, ears, svg, sockets, on }) {
    this.rail = { eye: eyes, ear: ears }
    this.svg = svg; this.sockets = sockets; this.on = on
    this.picked = { eye: null, ear: null }
    this.rows = { eye: [], ear: [] }
    this.hidden = { eye: false, ear: false }
    this.cable = { eye: this.make('eye'), ear: this.make('ear') }
    this.carry = null
    this.last = performance.now()
    const loop = now => { this.step(Math.min(.032, (now - this.last) / 1000)); this.last = now; requestAnimationFrame(loop) }
    requestAnimationFrame(loop)
  }
  make(kind) {
    const g = document.createElementNS(NS, 'g')
    g.setAttribute('class', `cable ${kind}`)
    g.innerHTML = '<path class="shade"/><path class="line"/><path class="shine"/><g class="plug"><circle class="grab" r="26"/><rect x="-7" y="-7.5" width="22" height="15" rx="5"/><rect class="tip" x="-15" y="-3.5" width="10" height="7" rx="2"/></g>'
    this.svg.append(g)
    const plug = $('.plug', g)
    plug.addEventListener('pointerdown', e => {
      if (!this.picked[kind]) return
      e.preventDefault(); plug.setPointerCapture(e.pointerId)
      this.carry = { kind, from: this.picked[kind], x: e.clientX, y: e.clientY, moved: false }
    })
    plug.addEventListener('pointermove', e => { const c = this.carry; if (c) { c.moved ||= Math.hypot(e.clientX - c.x, e.clientY - c.y) > 4; c.x = e.clientX; c.y = e.clientY; this.near() } })
    const drop = () => {
      const c = this.carry; if (!c) return
      const n = this.near(); this.carry = null
      for (const j of this.rail[kind].querySelectorAll('.jack')) j.classList.remove('near')
      if (!c.moved) return
      if (n && n.id !== c.from) this.on(kind, n.id); else if (!n) this.on(kind, null)
    }
    plug.addEventListener('pointerup', drop); plug.addEventListener('pointercancel', drop)
    return { g, plug, x: 0, y: 0, vx: 0, vy: 0, sag: 0, vs: 0, there: false, shown: 0 }
  }
  near() { // the jack under the plug being carried
    const { kind, x, y } = this.carry
    let best = null, d = 74
    for (const j of this.rail[kind].querySelectorAll('.jack')) { const b = $('.port', j).getBoundingClientRect(), r = $('.hole', j).getBoundingClientRect(), q = Math.min(Math.hypot(b.x + 6 - x, b.y + 6 - y), Math.hypot(r.x + r.width / 2 - x, r.y + r.height / 2 - y)); j.classList.remove('near'); if (q < d) { d = q; best = j } }
    best?.classList.add('near')
    return best && { id: best.dataset.id }
  }

  update(sources) {
    this.fill('eye', sources.eyes); this.fill('ear', sources.ears)
  }
  fill(kind, rows) {
    const rail = this.rail[kind], list = $('.jacks', rail), shown = rows.filter(r => !r.hidden || this.hidden[kind] || r.id === this.picked[kind]), gone = rows.filter(r => r.hidden).length
    this.rows[kind] = shown
    const have = new Map([...list.children].map(n => [n.dataset.id, n]))
    shown.forEach((s, i) => {
      let j = have.get(s.id)
      if (!j) {
        j = el(`<button type="button" class="jack ${kind}" data-id="${esc(s.id)}" style="--i:${i}"><span class="hole">${kind === 'eye' ? '<img alt="" hidden><i class="lid"></i>' : `<i class="bars"><b></b><b></b><b></b><b></b><b></b></i>`}<i class="port"></i></span><span class="text"><b></b><small></small></span></button>`)
        j.onclick = () => this.on(kind, this.picked[kind] === s.id ? null : s.id)
      }
      have.delete(s.id)
      if (list.children[i] !== j) list.insertBefore(j, list.children[i] || null)
      this.dress(j, s, kind)
    })
    for (const n of have.values()) n.remove()
    const more = $('.more', rail)
    more.hidden = !gone
    more.textContent = this.hidden[kind] ? 'Hide them again' : `Show ${gone} hidden`
    more.onclick = () => { this.hidden[kind] = !this.hidden[kind]; this.fill(kind, rows) }
    $('.none', rail).hidden = shown.length > 0
  }
  dress(j, s, kind) {
    const on = this.picked[kind] === s.id
    j.ariaPressed = on
    j.classList.toggle('offline', !s.online); j.classList.toggle('live', s.state === 'live'); j.classList.toggle('hid', s.hidden)
    $('.text b', j).textContent = s.name
    const state = !s.online ? 'Not connected' : s.state === 'trouble' ? s.message : s.state === 'starting' ? 'Waking up' : s.state === 'live' ? (kind === 'eye' ? (s.size ? `${Math.min(...s.size)}p, ${Math.round(s.fps)} fps` : 'On') : 'Listening') : kind === 'eye' ? (s.kind === 'phone' ? 'Phone, ready' : 'Ready') : s.kind === 'playback' ? 'Sound output' : s.kind === 'phone' ? 'Phone, ready' : 'Ready'
    $('.text small', j).textContent = state
    j.title = `${s.name}: ${state}`
    if (kind === 'eye') {
      const im = $('img', j), stamp = s.state === 'live' ? Math.floor(Date.now() / 8000) : im.dataset.stamp || 'first'
      if (String(stamp) !== im.dataset.stamp) { im.dataset.stamp = stamp; const n = new Image(); n.onload = () => { im.src = n.src; im.hidden = false }; n.src = `${API}/eyes/${s.id}/thumb.jpg?${stamp}` }
    }
  }
  pick(kind, id) {
    this.picked[kind] = id
    for (const j of this.rail[kind].querySelectorAll('.jack')) j.ariaPressed = j.dataset.id === id
    if (id) $(`.jack[data-id="${CSS.escape(id)}"]`, this.rail[kind])?.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: still.matches ? 'auto' : 'smooth' })
  }
  level(v) { this.rail.ear.querySelectorAll('.jack').forEach(j => { if (j.ariaPressed === 'true') j.style.setProperty('--l', v.toFixed(3)); else j.style.removeProperty('--l') }) }

  step(dt) {
    const o = this.svg.getBoundingClientRect()
    for (const kind of ['eye', 'ear']) {
      const c = this.cable[kind], port = this.picked[kind] && $(`.jack[data-id="${CSS.escape(this.picked[kind])}"] .port`, this.rail[kind]), sock = this.sockets[kind].getBoundingClientRect()
      const sx = sock.x + sock.width / 2 - o.x, sy = sock.y + sock.height / 2 - o.y
      const upright = matchMedia('(max-width: 860px)').matches
      let tx = sx + (kind === 'eye' ? -90 : 90), ty = o.height + 160 // unplugged: it falls away
      let clip = false
      if (port) { const p = port.getBoundingClientRect(), r = this.rail[kind].getBoundingClientRect(); tx = p.x + p.width / 2 - o.x; ty = p.y + p.height / 2 - o.y; clip = p.y < r.y - 8 || p.y > r.bottom || p.x < r.x - 8 || p.x > r.right + 8 }
      const held = this.carry?.kind === kind && this.carry.moved
      if (held) { tx = this.carry.x - o.x; ty = this.carry.y - o.y }
      if (!c.there) { c.x = sx; c.y = o.height + 160; c.there = true }
      if (still.matches) { c.x = tx; c.y = ty; c.vx = c.vy = 0 } else for (let i = 0; i < 2; i++) {
        const h = dt / 2, k = held ? 900 : 210, d = held ? 60 : 21
        c.vx += ((tx - c.x) * k - c.vx * d) * h; c.vy += ((ty - c.y) * k - c.vy * d) * h
        c.x += c.vx * h; c.y += c.vy * h
      }
      const far = Math.hypot(sx - c.x, sy - c.y), wide = Math.max(30, Math.abs(sx - c.x) * .62), sagTo = upright ? 10 + far * .1 : 22 + far * .17
      c.vs += ((sagTo - c.sag) * 90 - c.vs * 9 + Math.abs(c.vx) * .7) * dt; c.sag = still.matches ? sagTo : c.sag + c.vs * dt
      const dir = kind === 'eye' ? 1 : -1
      const d = upright
        ? `M${c.x} ${c.y}C${c.x - dir * 34} ${c.y + 6} ${sx - dir * 24} ${sy + 30 + far * .3} ${sx} ${sy}`
        : `M${c.x} ${c.y}C${c.x + dir * wide} ${c.y + c.sag * .75} ${sx - dir * wide} ${sy + c.sag} ${sx} ${sy}`
      for (const p of c.g.querySelectorAll('path')) p.setAttribute('d', d)
      const a = upright ? (kind === 'eye' ? 176 : 4) : (kind === 'eye' ? Math.atan2(c.sag * .75, wide) * 57.3 : 180 - Math.atan2(c.sag * .75, wide) * 57.3)
      c.plug.setAttribute('transform', `translate(${c.x} ${c.y}) rotate(${a})`)
      c.g.style.opacity = c.y > o.height + 120 || (clip && !held) ? 0 : 1
      c.g.classList.toggle('held', !!held)
    }
  }
}
