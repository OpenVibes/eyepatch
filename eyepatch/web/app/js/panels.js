// The trays above the dock, and the dialogs: devices, account, the Mac's remote.
import { call } from './api.js'
import { EFFECTS, LOOKS, AIR } from './effects.js'
import { $, ago, choices, dialog, el, esc, icon, say, slider, toggle, tried } from './ui.js'
import { FRESH } from './stage.js'

let shelf = null
const backdrops = () => (shelf ||= fetch('backdrops/backdrops.json').then(r => r.json()))
const plus = v => (v > 0 ? '+' : '') + Math.round(v * 100)

// Tiles that show the real picture through each effect, one drawn per beat.
function samples(ui, items, key, pick) {
  const { stage } = ui
  const row = el('<div class="tiles"></div>')
  const tiles = items.map(([id, name]) => {
    const b = el(`<button type="button" class="tile" aria-pressed="${stage.set[key] === id}"><canvas width="192" height="108"></canvas><span>${esc(name)}</span></button>`)
    b.onclick = () => { pick(id); for (const t of tiles) t.b.ariaPressed = t.id === stage.set[key] }
    row.append(b)
    return { b, id, c: $('canvas', b).getContext('2d') }
  })
  let i = 0
  const beat = setInterval(() => { for (let n = 0; n < 2; n++) { const t = tiles[i++ % tiles.length], r = t.b.getBoundingClientRect(); if (stage.live && r.right > 0 && r.left < innerWidth) stage.sample(t.c, { [key]: t.id, ...(key === 'effect' ? { strength: EFFECTS.find(e => e[0] === t.id)[2], air: 'none' } : { effect: 'none', air: 'none' }) }) } }, 50)
  return { row, close: () => clearInterval(beat) }
}

export const trays = {
  look(ui) {
    const s = ui.stage.set
    const { row, close } = samples(ui, LOOKS, 'look', id => { s.look = id; ui.save() })
    const sl = [['light', 'Light'], ['contrast', 'Contrast'], ['warmth', 'Warmth'], ['colour', 'Colour']].map(([k, t]) => slider(t, { min: -1, max: 1, value: s[k], reset: 0, show: plus }, v => { s[k] = v; ui.save() }))
    sl.push(slider('Vignette', { value: s.vignette, reset: 0 }, v => { s.vignette = v; ui.save() }))
    const g = el('<div class="sliders"></div>'); g.append(...sl)
    const r = el(`<button type="button" class="quiet">${icon('reset')}Reset</button>`)
    r.onclick = () => { for (const k of ['look', 'light', 'contrast', 'warmth', 'colour', 'vignette']) s[k] = FRESH[k]; ui.save(); ui.reopen() }
    g.append(r)
    return { body: [row, g], close }
  },
  effects(ui) {
    const s = ui.stage.set
    const strength = slider('Strength', { value: s.strength }, v => { s.strength = v; ui.save() })
    const { row, close } = samples(ui, EFFECTS, 'effect', id => { s.effect = id === s.effect ? 'none' : id; s.strength = EFFECTS.find(e => e[0] === s.effect)[2]; strength.set(s.strength); ui.save() })
    const g = el('<div class="sliders"></div>'), air = el('<div class="field"><span>In the air</span></div>')
    air.append(choices(AIR, s.air, v => { s.air = v; ui.save() }, 'In the air'))
    g.append(strength, air)
    return { body: [row, g], close }
  },
  backdrop(ui) {
    const s = ui.stage.set, box = el('<div class="tiles"></div>'), g = el('<div class="sliders"></div>')
    const blur = slider('Blur', { value: s.blur }, v => { s.blur = v; ui.save() })
    const paint = () => { for (const b of box.querySelectorAll('.tile')) b.ariaPressed = b.dataset.k === (s.back === 'picture' ? 'p:' + s.picture : s.back === 'colour' ? 'c:' + s.fill : s.back); blur.hidden = s.back !== 'blur' }
    const add = (key, name, art, go) => { const b = el(`<button type="button" class="tile" data-k="${esc(key)}">${art}<span>${esc(name)}</span></button>`); b.onclick = tried(async () => { await go(); paint(); ui.save() }); box.append(b) }
    add('none', 'My room', '<i class="art room"></i>', () => { s.back = 'none' })
    add('blur', 'Blurred', '<i class="art blurred"></i>', () => { s.back = 'blur' })
    add('grey', 'Colour on me', '<i class="art grey"></i>', () => { s.back = 'grey' })
    const file = el('<input type="file" accept="image/*" hidden>')
    file.onchange = tried(async () => { const f = file.files[0]; if (!f) return; s.back = 'picture'; s.picture = ''; ui.stage.backUrl = null; await ui.stage.picture(URL.createObjectURL(f)); s.picture = '\u0000own'; paint() })
    add('own', 'Your picture', `<i class="art own">${icon('plus')}</i>`, () => file.click())
    box.append(file)
    backdrops().then(list => {
      let group = ''
      for (const p of list) {
        if (p.group !== group) box.append(el(`<h3>${esc(group = p.group)}</h3>`))
        add('p:' + p.id, p.title, `<img alt="" loading="lazy" src="backdrops/thumbs/${p.id}.webp">`, async () => { await ui.stage.picture(`backdrops/${p.id}.jpg`); s.back = 'picture'; s.picture = p.id })
        box.lastChild.title = `${p.title}. ${p.by}, ${p.license}`
      }
      box.append(el('<h3>Plain</h3>'))
      for (const [c, n] of [['#5B1020', 'Wine'], ['#F7EDDD', 'Bone'], ['#140D0E', 'Ink'], ['#7FE0CB', 'Sea glass'], ['#FFC247', 'Yolk'], ['#00B140', 'Key green']]) add('c:' + c, n, `<i class="art" style="background:${c}"></i>`, () => { s.back = 'colour'; s.fill = c })
      paint()
      $('[aria-pressed=true]', box)?.scrollIntoView({ inline: 'center', block: 'nearest' })
    }).catch(() => say("The backdrops didn't load.", 'bad'))
    paint(); g.append(blur)
    return { body: [box, g] }
  },
  frame(ui) {
    const s = ui.stage.set, g = el('<div class="sliders"></div>')
    const zoom = slider('Zoom', { min: 1, max: 5, value: s.zoom, reset: 1, show: v => v.toFixed(1) + '×' }, v => { s.zoom = v; const m = .5 - .5 / v; s.panX = Math.min(m, Math.max(-m, s.panX)); s.panY = Math.min(m, Math.max(-m, s.panY)); ui.save() })
    const turn = el(`<button type="button" class="quiet">${icon('turn')}Turn</button>`), back = el(`<button type="button" class="quiet">${icon('reset')}Reset</button>`)
    turn.onclick = () => { s.turn = (s.turn + 1) % 4; ui.save() }
    back.onclick = () => { for (const k of ['zoom', 'panX', 'panY', 'turn', 'mirror']) s[k] = FRESH[k]; ui.save(); ui.reopen() }
    g.append(zoom, toggle('Mirror', s.mirror, v => { s.mirror = v; ui.save() }), turn, back, el('<p class="hint">Scroll on the picture to zoom, drag it to move.</p>'))
    return { body: g, changed: () => zoom.set(s.zoom) }
  },
  camera(ui) {
    const box = el('<div class="camera"></div>')
    let shown = null
    const draw = async () => {
      const r = ui.eyeRow
      const sign = r && JSON.stringify([r.id, r.online, r.quality, r.qualities, r.phone?.lens, r.phone?.lenses?.length, !!r.focus, r.hidden])
      if (sign === shown) { box.tick?.(r); return }
      shown = sign
      if (!r) return box.replaceChildren(el('<p class="hint">Patch in a camera to see its own settings.</p>'))
      const post = (path, body, method) => tried(() => call(`/eyes/${r.id}/${path}`, body, method))()
      const a = el('<div class="sliders"></div>'), ticks = []
      const name = el(`<label class="field"><span>Name</span><input value="${esc(r.name)}" maxlength="60"></label>`)
      $('input', name).onchange = tried(e => call(`/eyes/${r.id}`, { name: e.target.value }, 'PATCH'))
      a.append(name)
      if (r.qualities?.length > 1) { const f = el('<div class="field"><span>Size</span></div>'); f.append(choices(r.qualities.map(q => [q, q]), r.quality, v => post('quality', { quality: v }), 'Size')); a.append(f) }
      if (r.phone) {
        const p = r.phone
        if (p.lenses?.length > 1) { const f = el('<div class="field"><span>Lens</span></div>'); f.append(choices(p.lenses.map(l => [l.id, l.label]), p.lens, v => post('phone', { lens: v }), 'Lens')); a.append(f) }
        const lens = p.lenses?.find(l => l.id === p.lens) || { min_zoom: 1, max_zoom: 4 }
        let t; const z = slider('Zoom', { min: lens.min_zoom, max: Math.min(10, lens.max_zoom), step: .1, value: p.zoom || 1, reset: 1, show: v => v.toFixed(1) + '×' }, v => { clearTimeout(t); t = setTimeout(() => post('phone', { zoom: v }), 90) })
        a.append(z); ticks.push(x => z.set(x.phone.zoom || 1))
        if (p.has_torch) a.append(toggle('Torch', p.torch, v => post('phone', { torch: v })))
        const b = el('<p class="hint"></p>'); a.append(b); ticks.push(x => { b.textContent = [x.phone.model, x.phone.battery != null && `${x.phone.battery}% battery${x.phone.charging ? ', charging' : ''}`].filter(Boolean).join(', ') })
      }
      if (r.focus) {
        const f = el('<div class="field"><span>Focus</span></div>'), find = el(`<button type="button" class="quiet">${icon('find')}<span>Find focus</span></button>`)
        const auto = toggle('Auto', r.focus.auto, v => post('focus', { mode: v ? 'auto' : 'set', value: r.focus.value }))
        let t; const dist = slider('Distance', { min: r.focus.min, max: r.focus.max, step: 1, value: r.focus.value, show: v => v }, v => { clearTimeout(t); auto.ariaChecked = false; t = setTimeout(() => post('focus', { mode: 'set', value: v }), 80) })
        find.onclick = () => post('focus', { mode: 'find' })
        f.append(auto, find); a.append(f, dist)
        ticks.push(x => { if (!x.focus) return; dist.set(x.focus.value); auto.ariaChecked = x.focus.auto; find.disabled = x.focus.finding; $('span', find).textContent = x.focus.finding ? 'Looking for the sharpest point…' : 'Find focus' })
      }
      const hide = toggle('Keep off the list', r.hidden, v => tried(() => call(`/eyes/${r.id}`, { hidden: v }, 'PATCH'))())
      a.append(hide)
      const cols = [a]
      if (r.controls) {
        const c = el('<div class="sliders knobs"></div>'); cols.push(c)
        const fill = rows => {
          c.replaceChildren(...rows.map(k => {
            const set = v => tried(async () => { fill(await call(`/eyes/${r.id}/controls`, { id: k.id, value: v })) })()
            if (k.kind === 'bool') { const t = toggle(k.name, k.value, v => set(+v)); t.disabled = k.inactive; return t }
            if (k.kind === 'menu') { const f = el(`<label class="field"><span>${esc(k.name)}</span><select>${k.menu.map(m => `<option value="${m.value}" ${m.value === k.value ? 'selected' : ''}>${esc(m.name)}</option>`).join('')}</select></label>`); const q = $('select', f); q.disabled = k.inactive; q.onchange = () => set(+q.value); return f }
            const s = slider(k.name, { min: k.min, max: k.max, step: k.step || 1, value: k.value, reset: k.default, show: v => v }, () => {}), i = $('input', s)
            i.disabled = k.inactive; i.onchange = () => set(+i.value)
            return s
          }))
          if (rows.length) { const b = el(`<button type="button" class="quiet">${icon('reset')}All defaults</button>`); b.onclick = tried(async () => fill(await call(`/eyes/${r.id}/controls`, undefined, 'DELETE'))); c.append(b) }
          else c.append(el('<p class="hint">Its own settings show up here once it has been on.</p>'))
        }
        call(`/eyes/${r.id}/controls`).then(fill).catch(() => {})
      }
      box.replaceChildren(...cols)
      box.tick = x => ticks.forEach(f => f(x)); box.tick(r)
    }
    draw()
    return { body: box, changed: draw }
  },
  sound(ui) {
    const g = el('<div class="sliders"></div>')
    let shown
    const draw = () => {
      const r = ui.earRow, sign = r?.id + '|' + r?.name + '|' + (ui.sound.volume > 0)
      if (sign === shown) return
      shown = sign
      if (!r) return g.replaceChildren(el('<p class="hint">Patch in a microphone: any of them goes with any camera.</p>'))
      const name = el(`<label class="field"><span>Name</span><input value="${esc(r.name)}" maxlength="60"></label>`)
      $('input', name).onchange = tried(e => call(`/ears/${r.id}`, { name: e.target.value }, 'PATCH'))
      const clean = r.filters?.includes('rnnoise') ? toggle('Noise filter', ui.clean, ui.setClean, 'Keeps voices, drops hum, fans and typing') : el('<p class="hint">This hub has no noise filter built in.</p>')
      const vol = slider('Volume here', { value: ui.sound.volume || ui.keep.get('volume', .8), reset: .8 }, v => { ui.keep.set('volume', v); if (ui.sound.volume) ui.sound.hear(Math.max(v, .001)) })
      const hide = toggle('Keep off the list', r.hidden, v => tried(() => call(`/ears/${r.id}`, { hidden: v }, 'PATCH'))())
      g.replaceChildren(name, clean, vol, hide, el('<p class="hint">The microphone is recorded with the picture even when you aren\'t listening here.</p>'))
    }
    draw()
    return { body: g, changed: draw }
  },
}

// --- devices ---

export async function devices(ui) {
  const box = el(`<div class="devices"><div class="pair"><button type="button" class="main">${icon('plus')}Pair a phone or a Mac</button><p class="hint">A phone becomes a camera and a microphone here. A Mac gets every camera and microphone for its calls.</p></div><ul></ul></div>`), list = $('ul', box)
  const kinds = { phone: 'Phone', mac: 'Mac', agent: 'Agent', browser: 'Browser', other: 'Device' }
  let count = -1
  const draw = async () => {
    const rows = await call('/devices')
    if (count >= 0 && rows.length > count) { say(`${rows.at(-1).name} is paired.`); paired?.() }
    count = rows.length
    list.replaceChildren(...rows.map(d => {
      const li = el(`<li>${icon(d.kind === 'mac' ? 'mac' : d.kind === 'phone' ? 'phone' : 'user')}<div><b>${esc(d.name)}</b><small>${kinds[d.kind] || 'Device'}${d.scope === 'view' ? ', can only watch' : ''}, ${d.seen_at ? 'here ' + ago(d.seen_at) : 'not seen yet'}</small></div><button type="button" class="quiet">Remove</button></li>`), b = $('button', li)
      b.onclick = tried(async () => { if (b.dataset.sure) { await call(`/devices/${d.id}`, undefined, 'DELETE'); await draw() } else { b.dataset.sure = 1; b.textContent = 'Remove for good?'; b.classList.add('bad'); setTimeout(() => { delete b.dataset.sure; b.textContent = 'Remove'; b.classList.remove('bad') }, 3500) } })
      return li
    }))
    if (!rows.length) list.append(el('<li class="hint">Nothing is paired yet.</li>'))
  }
  let paired = null
  const intro = $('.pair', box), fresh = intro.innerHTML
  const begin = () => { intro.innerHTML = fresh; intro.className = 'pair'; paired = null; $('.main', intro).onclick = go }
  const go = tried(async () => {
    const p = await call('/pair', {})
    const { default: qr } = await import('../vendor/qrcode.mjs')
    const q = qr(0, 'M'); q.addData(p.link); q.make()
    intro.className = 'pair code'
    intro.replaceChildren(el(`<div class="qr">${q.createSvgTag({ cellSize: 4, margin: 0, scalable: true })}</div>`), el(`<div><p>Scan this with Eyepatch on the phone, or type the code there.</p><b class="digits">${p.code.replace(/(...)/, '$1 ')}</b><p class="hint">Server: <code>${esc(p.server)}</code><br><span></span></p><a class="quiet" href="${esc(p.link)}">Open in Eyepatch on this Mac</a></div>`))
    const left = $('span', intro), clock = setInterval(() => { const s = Math.round(p.expires_at - Date.now() / 1000); left.textContent = `Works once, for ${Math.floor(s / 60)}:${String(Math.max(0, s % 60)).padStart(2, '0')}`; if (s <= 0 || !intro.isConnected) { clearInterval(clock); if (intro.isConnected) begin() } }, 500)
    paired = () => { clearInterval(clock); begin() }
  })
  begin()
  await draw()
  const key = el(`<details><summary>A key for an agent or a script</summary><form class="inline"><input name="name" placeholder="Name, for example Claude" required maxlength="60"><select name="scope"><option value="full">Can change things</option><option value="view">Can only watch</option></select><button class="quiet">Make a key</button></form><p class="hint">Agents connect to <code>${location.origin}/mcp</code>.</p></details>`)
  $('form', key).onsubmit = tried(async e => {
    e.preventDefault()
    const r = await call('/devices', { ...Object.fromEntries(new FormData(e.target)), kind: 'agent' })
    const out = el(`<p class="key"><code>${esc(r.key)}</code><button type="button" class="round" aria-label="Copy">${icon('copy')}</button><small>Shown once. Keep it somewhere safe.</small></p>`)
    $('button', out).onclick = async () => { const c = $('code', out); try { await navigator.clipboard.writeText(r.key); say('Copied.') } catch { getSelection().selectAllChildren(c); document.execCommand('copy'); say('Copied.') } }
    key.append(out); e.target.reset(); count = -1; await draw()
  })
  box.append(key)
  const d = dialog('Devices', box, true)
  ui.devices = () => draw().catch(() => {})
  d.addEventListener('close', () => { ui.devices = null })
}

// --- account ---

export async function account(ui) {
  const log = await call('/activity?limit=12')
  const box = el(`<div class="account"><p><b>${esc(ui.me.user.name)}</b><br><small>${esc(ui.me.user.email)}</small></p>
    <form><h3>Change the password</h3><label>Now<input type="password" name="current" autocomplete="current-password" required></label><label>New, at least ${ui.me.min_password} characters<input type="password" name="new" minlength="${ui.me.min_password}" autocomplete="new-password" required></label><button class="quiet">Change it</button></form>
    <h3>Lately</h3><ol class="log">${log.map(r => `<li><span><b>${esc(r.who)}</b> ${esc(r.what)}</span><small>${ago(r.at)}</small></li>`).join('') || '<li>Nothing yet.</li>'}</ol>
    <div class="row"><button type="button" class="quiet" data-out>${icon('out')}Sign out</button><button type="button" class="quiet" data-all>Sign out everywhere</button></div></div>`)
  $('form', box).onsubmit = tried(async e => { e.preventDefault(); await call('/auth/password', Object.fromEntries(new FormData(e.target))); e.target.reset(); say('Changed. Other browsers have to sign in again.') })
  const d = dialog('Account', box)
  const leave = path => tried(async () => { await call(path, {}); d.close(); d.remove(); dispatchEvent(new Event('signed-out')) })
  $('[data-out]', box).onclick = leave('/auth/logout'); $('[data-all]', box).onclick = leave('/auth/everywhere')
}

// --- the Mac, from here ---

export function remote(ui, id) {
  const box = el('<div class="remote"></div>')
  const act = (action, value) => tried(() => call(`/studios/${id}/do`, value === undefined ? { action } : { action, value }))()
  let shown
  const draw = () => {
    const m = ui.sources.studios.find(x => x.id === id), s = m?.state || {}, sign = JSON.stringify([!!m, { ...s, level: 0 }])
    if (sign === shown) return
    shown = sign
    if (!m) return box.replaceChildren(el('<p class="hint">That Mac just closed Eyepatch.</p>'))
    const big = el(`<div class="big">${[['hide', 'cover', s.hidden ? 'Covered' : 'Cover', s.hidden], ['mute', s.muted ? 'quiet' : 'sound', s.muted ? 'Muted' : 'Mute', s.muted], ['record', 'record', s.recording ? 'Stop' : 'Record', s.recording], ['snapshot', 'snap', 'Picture', false]].map(([a, i, t, on]) => `<button type="button" data-a="${a}" aria-pressed="${!!on}" class="${a === 'record' ? 'red' : ''}">${i === 'record' ? '<i></i>' : icon(i)}<span>${t}</span></button>`).join('')}</div>`)
    big.onclick = e => { const b = e.target.closest('button'); if (b) act(b.dataset.a) }
    const parts = [el(`<p class="hint">${s.in_call ? 'A call is using the picture now.' : s.live ? 'On, no call yet.' : 'Resting.'}</p>`), big]
    if (s.scenes?.length) { const f = el('<div class="field"><span>Scene</span></div>'); f.append(choices(s.scenes.map(n => [n, n]), s.scene, v => act('scene', v), 'Scene')); parts.push(f) }
    if (s.reactions?.length) { const f = el('<div class="field"><span>React</span></div>'), c = el(`<div class="choices">${s.reactions.map(n => `<button type="button" data-r="${esc(n)}">${esc(n)}</button>`).join('')}</div>`); c.onclick = e => { const b = e.target.closest('button'); if (b) act('react', b.dataset.r) }; f.append(c); parts.push(f) }
    for (const [k, rows, t] of [['eye', ui.sources.eyes, 'Eye'], ['ear', ui.sources.ears, 'Ear']]) {
      const on = rows.filter(r => r.online && !r.hidden), mine = r => r.id === s[k] || String(s[k]).endsWith(':' + r.id)   // the Mac knows more hubs than this one
      const f = el(`<label class="field"><span>${t}</span><select>${on.some(mine) ? '' : `<option selected disabled>${esc(s[k + '_name'] || 'Something on the Mac')}</option>`}${on.map(r => `<option value="${r.id}" ${mine(r) ? 'selected' : ''}>${esc(r.name)}</option>`).join('')}</select></label>`)
      $('select', f).onchange = e => act(k, e.target.value); parts.push(f)
    }
    box.replaceChildren(...parts)
  }
  draw()
  const d = dialog(ui.sources.studios.find(x => x.id === id)?.name || 'Mac', box)
  ui.remote = draw
  d.addEventListener('close', () => { ui.remote = null })
}
