import { call, listen } from './api.js'
import { Bay } from './bay.js'
import { Stage, FRESH } from './stage.js'
import { Sound } from './sound.js'
import { EFFECTS, LOOKS, AIR } from './effects.js'
import { trays, devices, account, remote } from './panels.js'
import { $, el, esc, face, icon, say, tried } from './ui.js'

const root = $('#root')
const keep = { get: (k, d) => { try { return JSON.parse(localStorage.getItem('eyepatch.' + k)) ?? d } catch { return d } }, set: (k, v) => localStorage.setItem('eyepatch.' + k, JSON.stringify(v)) }
let running = null

addEventListener('signed-out', () => { running?.stop(); running = null; gate() })
start()

async function start() {
  let s
  try { s = await call('/auth/state') } catch { return root.replaceChildren(el(`<section class="gate"><div class="hello">${face()}<h1>The hub isn't answering</h1><p>Check that this device can reach it, then try again.</p><button class="main" onclick="location.reload()">Try again</button></div></section>`)) }
  s.signed_in ? app(s) : gate(s)
}

// --- the door ---

async function gate(state) {
  state ||= await call('/auth/state').catch(() => ({}))
  const first = state.needs_owner, min = state.min_password || 10
  const page = el(`<section class="gate"><div class="hello">${face()}<h1>${first ? 'Make it yours' : 'Welcome back'}</h1><p>${first ? 'The first account owns this hub. After it, the door closes.' : esc(state.hub || 'Your cameras')} </p>
    <form>${first ? '<label>Your name<input name="name" autocomplete="name" required maxlength="60"></label>' : ''}<label>Email<input name="email" type="email" autocomplete="username" required></label>
    <label>Password<input name="password" type="password" autocomplete="${first ? 'new' : 'current'}-password" required ${first ? `minlength="${min}"` : ''}></label>${first ? `<small>At least ${min} characters.</small>` : ''}
    <p class="wrong" role="alert"></p><button class="main">${first ? 'Create the account' : 'Sign in'}</button></form></div></section>`)
  $('form', page).onsubmit = async e => {
    e.preventDefault()
    const b = $('button', page), f = Object.fromEntries(new FormData(e.target))
    b.disabled = true
    try { await call(first ? '/auth/register' : '/auth/login', f); app(await call('/auth/state')) }
    catch (x) { $('.wrong', page).textContent = x.message; b.disabled = false }
  }
  root.replaceChildren(page)
  $('input', page).focus()
}

// --- the bay ---

function app(me) {
  running?.stop()
  const page = el(`<div class="app">
    <header class="top"><a class="brand" href="./" aria-label="Eyepatch">${icon('cover')}<b>Eyepatch</b></a><span class="hub"><i></i><b>${esc(me.hub)}</b></span><nav><span class="macs"></span>
      <button type="button" class="tool" data-open="devices">${icon('phone')}<span>Devices</span></button><button type="button" class="tool" data-open="account" aria-label="Account">${icon('user')}<span>${esc(me.user?.name || 'Account')}</span></button></nav></header>
    <div class="bay">
      <section class="rail eyes" aria-label="Cameras"><h2>Eye<small>your camera</small></h2><div class="jacks"></div><p class="none">No camera yet. Plug one into this computer, or pair a phone.</p><button type="button" class="more" hidden></button></section>
      <div class="space"><figure class="stage"><canvas width="1280" height="720" aria-label="The picture"></canvas>
        <div class="idle">${face()}<p><b>Patch in a camera</b><span>Click a camera, or press 1 to 9.</span></p></div>
        <div class="patch" aria-hidden="true"><img alt="" src="backdrops/patch.jpg"></div>
        <figcaption><span class="rec" hidden><i></i><b>0:00</b></span><span class="note"></span></figcaption>
        <i class="socket eye"></i><i class="socket ear"></i></figure></div>
      <section class="rail ears" aria-label="Microphones"><h2>Ear<small>your microphone</small></h2><div class="jacks"></div><p class="none">No microphone yet.</p><button type="button" class="more" hidden></button></section>
      <svg class="cables" aria-hidden="true"></svg>
    </div>
    <div class="tray" hidden></div>
    <nav class="dock" aria-label="Tools"><div class="tools">${[['look', 'Look'], ['effects', 'Effects'], ['backdrop', 'Backdrop'], ['frame', 'Frame'], ['camera', 'Camera'], ['sound', 'Sound']].map(([k, t]) => `<button type="button" data-tray="${k}" aria-expanded="false">${icon(k)}<span>${t}</span></button>`).join('')}</div>
      <div class="shoot"><button type="button" data-do="cover" aria-pressed="false" title="Cover the picture (H)">${icon('cover')}<span>Cover</span></button><button type="button" data-do="hear" aria-pressed="false" title="Listen (M)">${icon('quiet')}<span>Listen</span></button><button type="button" data-do="snap" title="Take a picture (S)">${icon('snap')}<span>Picture</span></button><button type="button" class="red" data-do="record" aria-pressed="false" title="Record (R)"><i></i><span>Record</span></button><button type="button" data-do="full" title="Full screen (F)">${icon('full')}<span>Full</span></button></div></nav>
  </div>`)
  root.replaceChildren(page)

  const stage = new Stage($('canvas', page)), sound = new Sound(), tray = $('.tray', page), note = $('.note', page), idle = $('.idle', page), space = $('.stage', page)
  const ui = { me, stage, sound, sources: { eyes: [], ears: [], studios: [] }, eye: null, ear: null, clean: keep.get('clean', true), covered: false, keep,
    save: () => keep.set('set', stage.set), get eyeRow() { return ui.sources.eyes.find(e => e.id === ui.eye) }, get earRow() { return ui.sources.ears.find(e => e.id === ui.ear) } }
  Object.assign(stage.set, FRESH, keep.get('set', {}))
  if (!EFFECTS.some(e => e[0] === stage.set.effect)) stage.set.effect = 'none'
  if (!LOOKS.some(e => e[0] === stage.set.look)) stage.set.look = 'natural'
  if (!AIR.some(e => e[0] === stage.set.air)) stage.set.air = 'none'

  const bay = new Bay({ eyes: $('.eyes', page), ears: $('.ears', page), svg: $('.cables', page), sockets: { eye: $('.socket.eye', page), ear: $('.socket.ear', page) }, on: (kind, id) => (kind === 'eye' ? patchEye(id) : patchEar(id)) })
  function patchEye(id) {
    ui.eye = id; keep.set('eye', id)
    bay.pick('eye', id); space.classList.remove('on'); space.classList.toggle('waiting', !!id)
    $('p', idle).innerHTML = id ? `<b>Opening ${esc(ui.eyeRow?.name || 'the camera')}</b><span>It only films while someone watches.</span>` : '<b>Patch in a camera</b><span>Click a camera, or press 1 to 9.</span>'
    note.textContent = ''
    stage.patch(id)
    ui.tray?.changed?.()
  }
  function patchEar(id) { ui.ear = id; keep.set('ear', id); bay.pick('ear', id); space.classList.toggle('hears', !!id); sound.patch(id, ui.clean); ui.tray?.changed?.() }
  ui.patchEar = patchEar
  ui.setClean = v => { ui.clean = v; keep.set('clean', v); if (ui.ear) sound.patch(ui.ear, v) }
  stage.onlive = () => { space.classList.add('on'); space.classList.remove('waiting') }
  stage.onerror = m => { space.classList.remove('on'); $('p', idle).innerHTML = `<b>${esc(ui.eyeRow?.online === false ? `${ui.eyeRow.name} isn't connected` : 'No picture yet')}</b><span>${esc(m)}</span>` }
  sound.onerror = m => { note.textContent = m }

  let person = null
  stage.onframe = bmp => {
    if (stage.set.back === 'none' || (stage.set.back === 'picture' && !stage.set.picture)) return
    if (person?.find) person.find(bmp, stage)
    else if (!person) { person = {}; note.textContent = 'Learning where you are…'; import('./person.js').then(async m => { await m.ready(); person = m; note.textContent = '' }).catch(() => { note.textContent = "This browser can't change the backdrop."; }) }
  }
  if (stage.set.back === 'picture' && stage.set.picture) stage.picture(`backdrops/${stage.set.picture}.jpg`).catch(() => {})

  // the trays above the dock
  const open = name => {
    const same = ui.tray?.name === name
    ui.tray?.close?.(); ui.tray = null
    for (const b of page.querySelectorAll('[data-tray]')) b.ariaExpanded = !same && b.dataset.tray === name
    tray.hidden = same || !name
    if (same || !name) return
    const t = trays[name](ui)
    ui.tray = { name, ...t }
    tray.replaceChildren(...[t.body].flat()); tray.scrollLeft = 0
    tray.className = `tray ${name}`
  }
  ui.reopen = () => { const n = ui.tray?.name; if (n) { ui.tray = null; open(n) } }
  for (const b of page.querySelectorAll('[data-tray]')) b.onclick = () => open(b.dataset.tray)
  $('[data-open=devices]', page).onclick = tried(() => devices(ui))
  $('[data-open=account]', page).onclick = tried(() => account(ui))

  // pictures and recordings
  const stamp = () => new Date().toLocaleString('sv').replace(' ', ' at ').replaceAll(':', '.')
  const save = (blob, ext) => { const a = el(`<a download="Eyepatch ${stamp()}.${ext}"></a>`); a.href = URL.createObjectURL(blob); a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 60000) }
  let rec = null
  const acts = {
    cover(b) { ui.covered = !ui.covered; b.ariaPressed = ui.covered; space.classList.toggle('covered', ui.covered); stage.covered = ui.covered; sound.shut(ui.covered) },
    hear(b) { const v = sound.volume ? 0 : keep.get('volume', .8); if (v && !ui.ear) return say('Patch in a microphone first.'); sound.hear(v); b.ariaPressed = !!v; b.innerHTML = `${icon(v ? 'loud' : 'quiet')}<span>${v ? 'Listening' : 'Listen'}</span>`; ui.tray?.changed?.() },
    async snap() { if (!stage.live) return say('Patch in a camera first.'); space.classList.remove('flash'); void space.offsetWidth; space.classList.add('flash'); save(await stage.snapshot(), 'jpg') },
    record(b) {
      if (rec) return rec.stop()
      if (!stage.live) return say('Patch in a camera first.')
      if (!window.MediaRecorder) return say("This browser can't record.", 'bad')
      const out = stage.canvas.captureStream(30)
      if (ui.ear) { sound.wake(); for (const t of sound.record.stream.getAudioTracks()) out.addTrack(t) }
      const type = ['video/mp4;codecs=avc1.640028,mp4a.40.2', 'video/webm;codecs=vp9,opus', 'video/webm', 'video/mp4'].find(t => MediaRecorder.isTypeSupported(t)) || ''
      const parts = [], began = Date.now(), badge = $('.rec', page)
      rec = new MediaRecorder(out, { mimeType: type, videoBitsPerSecond: 9e6 })
      rec.ondataavailable = e => e.data.size && parts.push(e.data)
      const clock = setInterval(() => { const s = Math.floor((Date.now() - began) / 1000); $('b', badge).textContent = `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}` }, 250)
      rec.onstop = () => { clearInterval(clock); badge.hidden = true; b.ariaPressed = false; $('span', b).textContent = 'Record'; rec = null; if (parts.length) save(new Blob(parts, { type }), type.includes('mp4') ? 'mp4' : 'webm'); say('Saved to your downloads.') }
      rec.start(1000)
      badge.hidden = false; $('b', badge).textContent = '0:00'; b.ariaPressed = true; $('span', b).textContent = 'Stop'
    },
    full() { document.fullscreenElement ? document.exitFullscreen() : (space.requestFullscreen || space.webkitRequestFullscreen)?.call(space) },
  }
  for (const b of page.querySelectorAll('[data-do]')) b.onclick = tried(() => acts[b.dataset.do](b))

  // moving the picture about
  let grab = null
  const canvas = stage.canvas, pan = (dx, dy) => { const s = stage.set, m = Math.max(0, .5 - .5 / s.zoom); s.panX = Math.min(m, Math.max(-m, s.panX + dx)); s.panY = Math.min(m, Math.max(-m, s.panY + dy)) }
  canvas.addEventListener('pointerdown', e => { if (stage.set.zoom > 1) { grab = [e.clientX, e.clientY]; canvas.setPointerCapture(e.pointerId) } })
  canvas.addEventListener('pointermove', e => { if (!grab) return; const b = canvas.getBoundingClientRect(), z = stage.set.zoom; pan((grab[0] - e.clientX) / b.width / z * (stage.set.mirror ? 1 : 1), (e.clientY - grab[1]) / b.height / z); grab = [e.clientX, e.clientY] })
  const release = () => { if (grab) { grab = null; ui.save() } }
  canvas.addEventListener('pointerup', release); canvas.addEventListener('pointercancel', release)
  canvas.addEventListener('wheel', e => { if (!stage.live) return; e.preventDefault(); stage.set.zoom = Math.min(5, Math.max(1, stage.set.zoom * Math.exp(-e.deltaY * .003))); pan(0, 0); ui.tray?.changed?.(); ui.save() }, { passive: false })

  const keys = e => {
    if (e.target.closest('input,textarea,select,dialog') || e.metaKey || e.ctrlKey || e.altKey) return
    const n = +e.key, hit = k => $(`[data-do=${k}]`, page).click()
    if (n >= 1 && bay.rows.eye[n - 1]) patchEye(bay.rows.eye[n - 1].id)
    else if (e.key === 'Escape') open(null)
    else ({ h: () => hit('cover'), m: () => hit('hear'), s: () => hit('snap'), r: () => hit('record'), f: () => hit('full') })[e.key.toLowerCase()]?.()
  }
  addEventListener('keydown', keys)

  // news from the hub
  let greeted = false
  const macs = $('.macs', page)
  const stop = listen(s => {
    const were = ui.sources
    ui.sources = s
    bay.update(s)
    if (!greeted) {
      greeted = true
      const eye = keep.get('eye'), ear = keep.get('ear')
      page.classList.add('in')
      if (s.eyes.some(e => e.id === eye && e.online)) patchEye(eye)
      if (s.ears.some(e => e.id === ear && e.online)) patchEar(ear)
    }
    const r = ui.eyeRow
    if (r && stage.live) note.textContent = r.size ? `${r.name}, ${Math.min(...r.size)}p` : r.name
    if (r?.online && were.eyes.find(e => e.id === r.id)?.online === false) stage.patch(r.id)
    const list = JSON.stringify(s.studios.map(m => [m.id, m.name, m.state.recording, m.state.in_call]))
    if (macs.dataset.list !== list) { macs.dataset.list = list; macs.replaceChildren(...s.studios.map(m => { const b = el(`<button type="button" class="tool mac ${m.state.in_call ? 'busy' : ''}">${icon('mac')}<span>${esc(m.name)}</span></button>`); b.onclick = () => remote(ui, m.id); return b })) }
    ui.tray?.changed?.(); ui.remote?.(); ui.devices?.()
  }, ok => page.classList.toggle('lost', !ok))
  const meter = setInterval(() => bay.level(ui.ear ? sound.level : 0), 60)

  running = { stop() { stop(); clearInterval(meter); removeEventListener('keydown', keys); stage.stop(); sound.patch(null); if (rec) rec.stop() } }
  if (!stage.g) say("This browser can't draw the picture (it has no WebGL 2).", 'bad')
}
