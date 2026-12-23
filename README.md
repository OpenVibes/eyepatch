<p align="center">
  <img src="brand/icon.svg" width="96" height="96" alt="Eyepatch icon: a bone-coloured face with a wine-red eyepatch over one eye and a camera lens for the other">
</p>

<h1 align="center">Eyepatch</h1>

<p align="center">
  <b>Patch any camera into any call.</b><br>
  Pick one camera and one microphone from any of your devices: this Mac, the webcam on another computer, the phone in your pocket. Change the room behind you, clean up the sound, and join the call.<br>
  Runs on your own machines. No cloud, no account anywhere else, no telemetry.
</p>

<p align="center">
  <a href="https://eyepatch.servewell.site/"><b>Website</b></a> ·
  <a href="https://github.com/OpenVibes/eyepatch/releases/latest/download/Eyepatch_demo.mp4">Film (25 s)</a> ·
  <a href="https://github.com/OpenVibes/eyepatch/releases/latest/download/Eyepatch-mac.dmg">Mac app</a> ·
  <a href="https://github.com/OpenVibes/eyepatch/releases/latest/download/Eyepatch-android.apk">Android APK</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#the-camera-in-your-call-app">The call camera</a> ·
  <a href="#agents">Agents</a> ·
  <a href="#privacy">Privacy</a>
</p>

<p align="center">
  <img src="docs/screenshots/studio.webp" width="100%" alt="The Mac app: cameras on the left, microphones on the right, a cable from the chosen one of each to the picture in the middle, and a row of backdrops below">
</p>

Your best camera is rarely on the computer you take the call on. Eyepatch puts every camera and every microphone you own on one patch bay. Cameras are on the left, microphones on the right, and you drag a cable from one of each. They are always chosen separately, so the picture can come from the phone on a shelf while the sound comes from your headset.

## Features

**The patch bay**

- **Any camera.** This Mac's cameras, USB cameras on a Linux computer, your Android phone, a window or a whole screen.
- **Any microphone.** The same devices, on their own. What another computer is playing counts too.
- **Cover.** One click, or ⌃⌥⌘P from any app, drops the eyepatch over the picture and silences the sound.
- **Scenes.** A scene remembers the camera, the microphone and everything you set. Five are ready to use, and ⌃⌥⌘N jumps to the next one.

**The picture**

- **30 backdrops.** Rooms, drawn ones, paintings and a nebula. Or your own picture, a colour, or your real room blurred.
- **18 effects and 8 looks.** On everything, only on you, or only on the room behind you.
- **Light and framing.** Face light, colour and detail, auto framing, zoom, turn and mirror.
- **On screen.** A name tag, live captions, a clock, props that follow your face, and snow, rain, lights or embers.
- **A second camera.** Your desk, a screen, a film or a guest, in a corner or side by side.

**The sound**

- **Two noise filters.** *Steady* takes out fans, keys and hum on any device. *Only my voice* uses Apple's voice isolation on the Mac and takes out everything that isn't you.
- **Tone and character.** Five tones, and six voices for when the meeting has gone on too long.
- **Reactions and sound pads.** Six of each, from a click or, with hand signs on, a gesture.

**After the call**

- **Record** the finished picture with the finished sound, or take a still.
- **Edit it right there.** Split, reorder, cut the silences, change the speed, add a title, captions and music. Save it as a film, a small file, a GIF or only the sound, in 16:9, 1:1, 4:5 or 9:16.

**Your phone**

- **A camera.** Prop it up and it shows up on the patch bay. Its lens, zoom and light are worked from the Mac, and it keeps filming with its screen off.
- **A viewer.** Look through any of your cameras from the sofa.
- **A remote.** Cover, mute, scenes and reactions for the Mac while you talk.

<table>
  <tr>
    <td><img src="docs/screenshots/effects.webp" alt="The effects tray under the picture, with each effect shown on your own face"></td>
    <td><img src="docs/screenshots/backdrop.webp" alt="A person cut out in front of a green room, with a phone's camera in a circle in the corner"></td>
  </tr>
  <tr>
    <td align="center"><sub>Effects, previewed on your own picture</sub></td>
    <td align="center"><sub>Another room, and your phone as a second camera</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/editor.webp" alt="The editor: a recorded take on a timeline with its cuts, titles and formats"></td>
    <td><img src="docs/screenshots/web.webp" alt="The web app: the same patch bay in a browser"></td>
  </tr>
  <tr>
    <td align="center"><sub>The editor</sub></td>
    <td align="center"><sub>The same patch bay in a browser</sub></td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/phone-camera.webp" width="30%" alt="The Android app as a camera">
  <img src="docs/screenshots/phone-watch.webp" width="30%" alt="The Android app looking through another camera">
  <img src="docs/screenshots/phone-remote.webp" width="30%" alt="The Android app as a remote for the Mac">
</p>

<sub>Screenshots come from <code>eyepatch demo</code>, whose cameras show centuries-old portraits from The Metropolitan Museum of Art's open collection.</sub>

## How it fits together

| Part | What it does | Needs |
|---|---|---|
| **Hub** (`eyepatch/`, `server/`) | Offers a computer's cameras and microphones to your other devices, and carries your phone's. Has the web app and the MCP server. | Linux, Docker |
| **Mac app** (`macos/`) | The studio. Works alone, or with a hub. | macOS 14 |
| **Android app** (`android/`) | Camera, viewer and remote. | Android 10, a hub |
| **Web app** (`eyepatch/web/`) | Viewer and studio in a browser. | A hub |

You only need the parts you want. For the cameras and microphones already on your Mac, the Mac app is enough.

## Quick start

**The hub**, on a Linux computer with Docker and Compose v2:

1. Get the code.

   ```sh
   git clone https://github.com/OpenVibes/eyepatch.git && cd eyepatch/server
   ```

2. Copy `.env.example` to `.env` and set `EYEPATCH_HOST` to the address it should listen on. Use one on a private network, such as the computer's VPN address. Without it the hub only listens on the computer itself.

   ```sh
   cp .env.example .env
   ```

3. Start it.

   ```sh
   docker compose up -d --build
   ```

4. Open `http://<server>:8970/app/` and make your account. The first account owns the hub, and registration closes behind it.

**Your phone.** Install the [APK](https://github.com/OpenVibes/eyepatch/releases/latest/download/Eyepatch-android.apk), open Devices in the web app, and scan the code it shows.

**Your Mac.** Open the [DMG](https://github.com/OpenVibes/eyepatch/releases/latest/download/Eyepatch-mac.dmg) and drag Eyepatch to Applications. It isn't notarised, so the first time macOS sends you to System Settings → Privacy & Security to press *Open Anyway*. Then add your hub with the same kind of code.

**Just looking?** With Python 3.12 or newer and ffmpeg installed, this starts a throwaway hub with made-up cameras (`demo@example.com` / `demo-password-1`):

```sh
pip install -e . && eyepatch demo --port 8971
```

## The camera in your call app

macOS only loads a virtual camera from an app signed by a developer team, so the downloadable Mac app comes without one. There are two ways round it.

- **Share the clean window.** The app can open a window that shows nothing but the finished picture. Share that window in the call.
- **Build it with your own team.** Put your Apple team ID in `macos/.team`, then:

  ```sh
  brew install xcodegen && cd macos && ./build.sh
  ```

  Allow the camera once in System Settings → General → Login Items & Extensions. From then on **Eyepatch** is in the camera list of every call app.

The **Eyepatch Microphone** is a small audio driver that you install from inside the app, with your password. Nobody has installed it from the public download yet, so please [open an issue](https://github.com/OpenVibes/eyepatch/issues) if your Mac refuses it.

## Settings

Put these in `server/.env`. All of them are optional.

| Setting | Default | What it does |
|---|---|---|
| `EYEPATCH_HOST` | `127.0.0.1` | The address the hub listens on |
| `EYEPATCH_PORT` | `8970` | Its port |
| `EYEPATCH_NAME` | the computer's name | What the apps call this computer |
| `EYEPATCH_PUBLIC_URL` | from the request | The address in pairing codes |
| `EYEPATCH_CAMERAS` | `auto` | `auto`, `off`, or a list of `/dev/v4l/by-id/…` paths |
| `EYEPATCH_SOUND` | `auto` | `auto` or `off` |
| `VIDEO_GID` | `44` | The group that owns the cameras: `getent group video` |

Lost the password? `docker exec -it eyepatch-hub-1 eyepatch reset-password --email you@example.com`

## Agents

The hub speaks [MCP](https://modelcontextprotocol.io) at `/mcp`. An agent can look through a camera, focus it, change its controls, work a phone's zoom and light, and run the Mac's scenes and Cover. Make a key for it under Devices, then for example:

```sh
claude mcp add --transport http eyepatch http://<server>:8970/mcp --header "Authorization: Bearer <key>"
```

A key made with *view* can look and listen but not change anything. The REST API is described in [CONTRACT.md](CONTRACT.md).

## Privacy

- The hub passes pictures and sound between your devices and saves neither. Recordings stay on the device that made them.
- A camera or a microphone is on only while someone is using it, plus five seconds.
- Finding you in the picture, the effects and the noise filters all run on your own device.
- Nothing is sent anywhere else. Every file the web app loads comes from your hub.
- The hub talks plain HTTP. Keep it on a private network or a VPN, never on a public address.

## Development

```sh
pip install -e ".[test]" && pytest -q     # the hub
macos/build.sh dmg                        # the Mac app, without a team
android/build.sh test                     # the Android app
```

## Credits

- [RNNoise](https://github.com/xiph/rnnoise) by Jean-Marc Valin and Xiph.Org, BSD: the Steady noise filter.
- [BlackHole](https://github.com/ExistentialAudio/BlackHole) by Existential Audio, GPL-3.0: the call microphone is a renamed build of it. Its source and licence are in `macos/AudioDriver/BlackHole/`.
- [MediaPipe](https://github.com/google-ai-edge/mediapipe) by Google, Apache-2.0: finds you in the picture in the browser.
- Rooms by [Poly Haven](https://polyhaven.com), CC0. Paintings and portraits from [The Metropolitan Museum of Art](https://www.metmuseum.org/art/collection), CC0. The nebula by NASA, ESA, CSA and STScI. Each one's source is in `backdrops/backdrops.json`.
- [three.js](https://threejs.org), MIT, on the website. [Gabarito](https://github.com/naipefoundry/gabarito), OFL, everywhere.

## Licence

[MIT](LICENSE), except the audio driver in `macos/AudioDriver/BlackHole/`, which is GPL-3.0, and the parts above, which keep their own licences.
