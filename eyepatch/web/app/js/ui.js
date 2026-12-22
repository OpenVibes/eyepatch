// Small helpers: elements, icons, sliders, dialogs, messages.
export function el(html) {
  const t = document.createElement('template')
  t.innerHTML = html.trim()
  return document.importNode(t.content, true).firstElementChild // importNode: iPads show no picture for elements born inside a template
}
export const esc = s => String(s ?? '').replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`)
export const $ = (q, in_ = document) => in_.querySelector(q)
export const still = matchMedia('(prefers-reduced-motion: reduce)')

const P = {
  look: '<circle cx="12" cy="12" r="4"/><path d="M12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6 7 7M17 17l1.4 1.4M18.4 5.6 17 7M7 17l-1.4 1.4"/>',
  effects: '<path d="M4 20 14.5 9.5M13 11l-2-2"/><path d="M17 3v4M15 5h4M20 11v3M18.5 12.5h3M8 3v3M6.5 4.5h3"/>',
  backdrop: '<rect x="3" y="5" width="18" height="14" rx="3"/><path d="m4 17 5-5 3.5 3.5L15 13l5 4.5"/><circle cx="15.5" cy="9.2" r="1.3"/>',
  frame: '<path d="M7 3v14h14M3 7h14v14"/>', camera: '<circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="12" r="3.8"/><path d="M14.5 5.2h.01"/>',
  sound: '<path d="M4 10v4M8 6.5v11M12 3.5v17M16 7.5v9M20 10.5v3"/>', snap: '<circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="12" r="5" fill="currentColor" stroke="none"/>',
  full: '<path d="M9 4H4v5M15 4h5v5M9 20H4v-5M15 20h5v-5"/>', phone: '<rect x="7" y="2.5" width="10" height="19" rx="2.5"/><path d="M11 18.5h2"/>',
  user: '<circle cx="12" cy="8" r="4"/><path d="M4.5 20.5c1-4 4-5.5 7.5-5.5s6.5 1.5 7.5 5.5"/>', mac: '<rect x="4" y="5" width="16" height="11" rx="2"/><path d="M2 19.5h20"/>',
  close: '<path d="m6 6 12 12M18 6 6 18"/>', mirror: '<path d="M12 3v18M8 7l-5 10h5zM16 7l5 10h-5z"/>', turn: '<path d="M19 12a7 7 0 1 1-2.5-5.4M19 3v4.5h-4.5"/>',
  loud: '<path d="M4 9.5v5h3.5L12 18.5v-13L7.5 9.5zM15.5 9a4.2 4.2 0 0 1 0 6M18 6.5a8 8 0 0 1 0 11"/>', quiet: '<path d="M4 9.5v5h3.5L12 18.5v-13L7.5 9.5zM16 9.5l5 5M21 9.5l-5 5"/>',
  torch: '<path d="M7 3h10l-2.5 6v12h-5V9zM12 12.5v2"/>', find: '<path d="M4 8V5.5A1.5 1.5 0 0 1 5.5 4H8M16 4h2.5A1.5 1.5 0 0 1 20 5.5V8M20 16v2.5a1.5 1.5 0 0 1-1.5 1.5H16M8 20H5.5A1.5 1.5 0 0 1 4 18.5V16"/><circle cx="12" cy="12" r="2.5"/>',
  reset: '<path d="M5 12a7 7 0 1 0 2.5-5.4M5 3v4.5h4.5"/>', plus: '<path d="M12 5v14M5 12h14"/>', off: '<path d="M4 4l16 16M9.5 5.5A9.7 9.7 0 0 1 12 5.2c5 0 8.5 4 9.5 6.8a11.5 11.5 0 0 1-2.6 3.8M6 7.5A12 12 0 0 0 2.5 12c1 2.8 4.5 6.8 9.5 6.8a9.5 9.5 0 0 0 4-.9"/>',
  copy: '<rect x="8" y="8" width="12" height="12" rx="2.5"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/>', out: '<path d="M10 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h4M15 8l4 4-4 4M19 12H9"/>',
}
export const icon = n => n === 'cover'
  ? '<svg class="i fill" viewBox="0 0 24 24" aria-hidden="true"><g transform="rotate(-17 12 12)"><path d="M-2 6.6H26V8.3H-2z"/><path d="M1.6 6.9C4 6.2 8.2 6.2 10.7 6.9 11.1 11.6 9.2 16.4 6.2 16.4 3.1 16.4 1.2 11.6 1.6 6.9z"/></g><path fill-rule="evenodd" d="M16.7 8.6a5 5 0 1 0 0 10 5 5 0 0 0 0-10zm0 1.9a3.1 3.1 0 1 1 0 6.2 3.1 3.1 0 0 1 0-6.2z"/><circle cx="16.7" cy="13.6" r="1.350"/></svg>'
  : `<svg class="i" viewBox="0 0 24 24" aria-hidden="true">${P[n] || ''}</svg>`

// The face from the icon. Its lens looks at the pointer.
export const face = () => `<svg class="face" viewBox="0 0 1024 1024" role="img" aria-label="Eyepatch"><defs>
<linearGradient id="f1" x2=".25" y2="1"><stop stop-color="#FFF8EC"/><stop offset="1" stop-color="#EAD9BD"/></linearGradient><linearGradient id="f2" x2=".3" y2="1"><stop stop-color="#8A1B31"/><stop offset="1" stop-color="#4C0C1A"/></linearGradient>
<linearGradient id="f3" x2="1" y2="1"><stop stop-color="#FFE08A"/><stop offset=".45" stop-color="#FFC247"/><stop offset="1" stop-color="#D98718"/></linearGradient><radialGradient id="f4" cx=".38" cy=".32" r=".8"><stop stop-color="#5A3B46"/><stop offset=".42" stop-color="#2A171C"/><stop offset="1" stop-color="#0C0607"/></radialGradient><clipPath id="f5"><rect width="1024" height="1024" rx="229"/></clipPath></defs>
<g clip-path="url(#f5)"><rect width="1024" height="1024" fill="url(#f1)"/><g transform="translate(-62 -106) scale(1.13)"><g transform="rotate(-17 512 512)"><path d="M-300 322h1624v74H-300z" fill="url(#f2)"/><path d="M118 330C220 304 400 304 502 330 520 520 440 722 310 722 180 722 100 520 118 330Z" fill="url(#f2)"/><path d="M150 362C240 340 380 340 470 362 482 520 416 688 310 688 204 688 138 520 150 362Z" fill="none" stroke="#F7EDDD" stroke-opacity=".5" stroke-width="9" stroke-linecap="round" stroke-dasharray="26 22"/></g>
<circle cx="702" cy="560" r="212" fill="#140D0E"/><circle cx="702" cy="560" r="172" fill="none" stroke="url(#f3)" stroke-width="40"/><circle cx="702" cy="560" r="150" fill="url(#f4)"/><g class="gaze"><circle cx="702" cy="560" r="92" fill="none" stroke="#FFC247" stroke-opacity=".26" stroke-width="7"/><circle cx="702" cy="560" r="62" fill="#080405"/></g><circle cx="650" cy="500" r="42" fill="#FFFDF8"/><circle cx="762" cy="622" r="17" fill="#FFFDF8" fill-opacity=".7"/><path d="M452 850C520 880 600 872 664 822" fill="none" stroke="#140D0E" stroke-width="34" stroke-linecap="round"/></g></g></svg>`
addEventListener('pointermove', e => {
  for (const f of document.querySelectorAll('.face')) {
    const b = f.getBoundingClientRect(), x = e.clientX - (b.x + b.width * .71), y = e.clientY - (b.y + b.height * .51), d = Math.hypot(x, y) || 1, r = Math.min(1, d / 260) * 54
    $('.gaze', f).style.transform = `translate(${x / d * r}px, ${y / d * r}px)`
  }
}, { passive: true })

export function slider(label, { min = 0, max = 1, step = .01, value, reset, show = v => Math.round(v * 100) }, on) {
  const s = el(`<label class="slider"><span>${esc(label)}</span><output></output><input type="range" min="${min}" max="${max}" step="${step}" value="${value}" aria-label="${esc(label)}"></label>`)
  const i = $('input', s), o = $('output', s)
  const paint = () => { const a = (i.value - min) / (max - min), z = Math.min(1, Math.max(0, ((reset ?? min) - min) / (max - min))); i.style.setProperty('--a', Math.min(a, z)); i.style.setProperty('--b', Math.max(a, z)); o.textContent = show(+i.value) }
  i.oninput = () => { paint(); on(+i.value) }
  i.ondblclick = () => { if (reset !== undefined) { i.value = reset; paint(); on(reset) } }
  s.set = v => { if (document.activeElement !== i || !i.matches(':active')) { i.value = v; paint() } }
  paint()
  return s
}
export function choices(items, value, on, label = '') { // [[value, text]…]
  const d = el(`<div class="choices" role="group" aria-label="${esc(label)}">${items.map(([v, t]) => `<button type="button" data-v="${esc(v)}" aria-pressed="${v === value}">${esc(t)}</button>`).join('')}</div>`)
  d.onclick = e => { const b = e.target.closest('button'); if (!b) return; for (const x of d.children) x.ariaPressed = x === b; on(items.find(i => String(i[0]) === b.dataset.v)[0]) }
  return d
}
export function toggle(label, value, on, hint = '') {
  const b = el(`<button type="button" class="toggle" role="switch" aria-checked="${!!value}"><i></i><span>${esc(label)}${hint ? `<small>${esc(hint)}</small>` : ''}</span></button>`)
  b.onclick = () => { const v = b.ariaChecked !== 'true'; b.ariaChecked = v; on(v) }
  return b
}
export function say(text, kind = '') {
  let box = $('#say') || document.body.appendChild(el('<div id="say" role="status" aria-live="polite"></div>'))
  const m = el(`<p class="${kind}">${esc(text)}</p>`)
  box.append(m)
  setTimeout(() => { m.classList.add('go'); setTimeout(() => m.remove(), 300) }, 4200)
}
export const tried = f => async (...a) => { try { return await f(...a) } catch (e) { say(e.message, 'bad') } }

export function dialog(title, body, wide = false) {
  const d = el(`<dialog class="${wide ? 'wide' : ''}"><header><h2>${esc(title)}</h2><button type="button" class="round" aria-label="Close">${icon('close')}</button></header><div class="body"></div></dialog>`)
  $('.body', d).append(...[body].flat())
  const shut = () => { d.classList.add('shut'); setTimeout(() => { d.close(); d.remove() }, still.matches ? 0 : 200) }
  d.shut = shut
  $('header button', d).onclick = shut
  d.addEventListener('cancel', e => { e.preventDefault(); shut() })
  d.addEventListener('pointerdown', e => { if (e.target === d) shut() })
  document.body.append(d)
  d.showModal()
  return d
}
export const ago = t => { const s = Date.now() / 1000 - t; return s < 60 ? 'just now' : s < 3600 ? `${Math.floor(s / 60)} min ago` : s < 86400 ? `${Math.floor(s / 3600)} h ago` : new Date(t * 1000).toLocaleDateString([], { day: 'numeric', month: 'short' }) }
