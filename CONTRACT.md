# Eyepatch contract, version 1

What the hub promises to the Mac, web and Android apps, and to agents. Frozen: only optional fields are ever added.

An **eye** is a camera, an **ear** is a microphone. They are chosen separately, always.

## Basics

- Base path `/api/v1`. JSON in and out. Errors are `{"error": "a sentence for a person"}` with a fitting status code.
- Sign in with `Authorization: Bearer <token>`: `eps_…` is a browser session (30 days, sliding), `epk_…` is a device key.
  Browsers use the cookie `eyepatch_session`; with it, every write needs the header `X-Eyepatch: 1`.
- A key is `full`, or `view` (watch, listen, read; no changes, no offering a camera).
- Open without signing in: `/`, `/app/` (its files), `GET /health`, `GET /auth/state`, `POST /auth/register` (first account only),
  `POST /auth/login`, `POST /pair/claim`.
- The hub keeps no pictures and no sound. A camera or microphone is on only while someone uses it, plus 5 seconds.

## Accounts and devices

| Call | Does |
|---|---|
| `GET /health` | `{app: "eyepatch", version, contract: 1}` |
| `GET /auth/state` | `{needs_owner, signed_in, user?, min_password}` |
| `POST /auth/register` `{email, password, name?}` | Makes the owner, then closes. Passwords have at least 10 characters. |
| `POST /auth/login` `{email, password}` | Sets the cookie, answers `{token, user}` |
| `POST /auth/logout`, `POST /auth/everywhere` | Ends this session, or all of them |
| `POST /auth/password` `{current, new}` | Changes it and ends the other sessions |
| `GET /devices` | `[{id, name, kind, scope, prefix, created_at, last_used_at}]`; kind `mac`, `phone`, `agent`, `other` |
| `POST /devices` `{name, kind, scope}` | `{key, device}`; the key is shown once |
| `DELETE /devices/{id}` | Its key stops working and its connections close |
| `POST /pair` `{scope?}` | `{code, link, expires_at}`; the code works once, for 10 minutes |
| `POST /pair/claim` `{code, name, kind}` | `{key, hub: {name}}` |

## Eyes and ears

`GET /sources` → `{hub: {name, version}, eyes: [Eye], ears: [Ear], studios: [Studio]}`.

```
Eye    {id, name, kind: usb|phone|demo, state: off|starting|live|busy|unplugged|error, message, online,
        size: [w,h]|null, fps, viewers, quality, qualities: ["1080p",…], focus: {auto,value,min,max,finding}|null,
        controls: bool, h264: bool, phone: Phone|null, hidden}
Ear    {id, name, kind: mic|playback|phone|demo, state, message, online, listeners, level: dB|null, eye: id|null,
        filters: ["rnnoise"], hidden}
Phone  {model, lenses: [{id,label,facing,min_zoom,max_zoom}], lens, zoom, torch, has_torch, rotation, battery, charging}
Studio {id, name, state: StudioState, online}
```

| Call | Does |
|---|---|
| `GET /eyes/{id}/stream.mjpeg` | Motion JPEG (`multipart/x-mixed-replace`), newest picture first; late ones are skipped |
| `GET /eyes/{id}/h264` | Phones only: records of `u32 length, u8 flags (1 config, 2 key), u8 quarter turns, u16 0, u64 µs, Annex B data`, big-endian |
| `GET /eyes/{id}/frame.jpg` | One fresh picture (turns the camera on for a moment) |
| `GET /eyes/{id}/thumb.jpg` | The last small picture still in memory, or 404. Never turns a camera on |
| `PATCH /eyes/{id}` `{name?, hidden?}`, same for `/ears/{id}` | Your own name for it |
| `POST /eyes/{id}/quality` `{quality}` | |
| `POST /eyes/{id}/focus` `{mode: auto|find|set, value?}` | `find` sweeps the lens and locks the sharpest point |
| `GET /eyes/{id}/controls` | `[{id, name, kind: int|bool|menu, min, max, step, default, value, inactive, menu}]` |
| `POST /eyes/{id}/controls` `{id, value}`, `DELETE /eyes/{id}/controls` | Set one, or put them all back |
| `POST /eyes/{id}/phone` `{lens?, zoom?, torch?}` | Works the phone from here |
| `GET /ears/{id}/stream.pcm?clean=off|rnnoise` | 16-bit little-endian, 48 kHz, mono |

## Sockets

- `WS /events`: `{type: "sources", …}` (the same body as `GET /sources`) when anything changes, at most 4 times a second.
- `WS /phone`: a phone offers its camera and microphone.
  - Phone → hub, text: `{type: "hello", name, model, uid, lenses, has_torch, mic}`, then `{type: "state", lens, zoom, torch, rotation, battery, charging}`.
  - Phone → hub, binary: `u8 kind (1 config, 2 key, 3 delta, 4 sound), u8 quarter turns clockwise, u16 0, u64 µs, data`; H.264 Annex B or 48 kHz mono s16le.
  - Hub → phone, text: `{type: "want", eye, ear, height, fps, bitrate}`, `{type: "set", lens?, zoom?, torch?}`, `{type: "key"}` (send a key frame), `{type: "viewers", count}`.
- `WS /studio`: the Mac app offers its remote.
  - App → hub: `{type: "hello", name, uid}`, `{type: "state", state}`; hub → app: `{type: "do", action, value?}`.
  - `StudioState {eye, ear, live, in_call, recording, hidden, muted, scene, scenes: [name], backdrop, effect, reactions: [name]}`.
  - `POST /studios/{id}/do` `{action, value?}`: `scene`, `hide`, `mute`, `record`, `snapshot`, `react`, `eye`, `ear`.

## MCP

`/mcp`, streamable HTTP, with a device key. Tools: `overview`, `look`, `list_controls`, `set_control`, `reset_controls`,
`set_quality`, `focus`, `phone_control`, `rename_source`, `studio_do`, `recent_activity`.
