// Talking to the hub.
export const API = '/api/v1'

export async function call(path, body, method) {
  const r = await fetch(API + path, {
    method: method || (body === undefined ? 'GET' : 'POST'),
    headers: { 'X-Eyepatch': '1', ...(body === undefined ? {} : { 'Content-Type': 'application/json' }) },
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  const out = await r.json().catch(() => ({}))
  if (r.status === 401 && !path.startsWith('/auth/')) dispatchEvent(new Event('signed-out'))
  if (!r.ok) throw new Error(out.error || 'Something went wrong on the hub.')
  return out
}

// Keeps the list of cameras, microphones and Macs current.
export function listen(on, state) {
  let ws, wait = 500, stopped = false
  const open = () => {
    if (stopped) return
    ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}${API}/events`)
    ws.onmessage = e => { wait = 500; state(true); on(JSON.parse(e.data)) }
    ws.onclose = e => {
      if (stopped) return
      if (e.code === 4401) return dispatchEvent(new Event('signed-out'))
      state(false)
      setTimeout(open, wait = Math.min(wait * 1.8, 8000))
    }
  }
  open()
  return () => { stopped = true; ws?.close() }
}

// Motion JPEG by hand: every whole picture as a Blob, always the newest one.
export async function pictures(id, signal, on) {
  const r = await fetch(`${API}/eyes/${id}/stream.mjpeg`, { signal })
  if (!r.ok) throw new Error((await r.json().catch(() => ({}))).error || 'The camera gave no picture.')
  const reader = r.body.getReader()
  let buf = new Uint8Array(1 << 20), n = 0
  const text = new TextDecoder('latin1')
  for (;;) {
    const { done, value } = await reader.read()
    if (done) throw new Error('The camera stopped.')
    if (n + value.length > buf.length) { const b = new Uint8Array(Math.max(buf.length * 2, n + value.length)); b.set(buf.subarray(0, n)); buf = b }
    buf.set(value, n); n += value.length
    let from = 0, last = null
    for (;;) {
      const head = text.decode(buf.subarray(from, Math.min(from + 300, n)))
      const m = /Content-Length: (\d+)\r\n\r\n/.exec(head)
      if (!m) break
      const start = from + m.index + m[0].length, end = start + +m[1]
      if (end > n) break
      last = buf.slice(start, end)
      from = end
    }
    if (from) { buf.copyWithin(0, from, n); n -= from }
    if (last) on(new Blob([last], { type: 'image/jpeg' }))
  }
}
