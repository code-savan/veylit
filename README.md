<p align="center">
  <img src="assets/AppIcon.png" width="128" alt="Veylit icon">
</p>

<h1 align="center">Veylit</h1>

<p align="center"><b>A Dynamic Island for your Mac.</b><br>
Music, focus, files and what's next, right where you already look.</p>

<p align="center">
  macOS 14+ · Apple silicon &amp; Intel · Native Swift · ~0% CPU at rest · No accounts, no tracking
</p>

---

Veylit turns the top of your screen into a living island. On a MacBook with a notch it wraps
around the camera. On Macs without one it draws a virtual notch in the same place, so it
always feels like part of the display rather than a window sitting on it.

## What it does

| | |
|---|---|
| **Now Playing** | Album art, the source app's icon (Spotify, Music, Chrome, VLC…), a live waveform tinted to the artwork, scrubbing, volume and output device. Two-finger swipe to skip. |
| **Lock Screen** | A glass now-playing card on the lock screen with play/pause and skip, or your focus timer or alarm when nothing's playing. |
| **Focus** | 15/25/50-minute or custom sessions with a progress ring in the menu bar, pause, +5 min, and optional keep-awake. |
| **Shelf** | Drop files on the island and pick them up anywhere. Preview, open, AirDrop. Originals never move. |
| **Up Next** | Your next meeting with a live countdown, and a **Join** button that finds the Zoom, Meet, Teams or Webex link for you. |
| **Quick Note** | One always-saved note. Pin its first line to the island as today's task. |
| **Alerts** | Alarms with snooze, focus completions, meeting reminders, low battery, and alerts from Shortcuts. |
| **HUDs** | Volume, brightness and charging appear in the island as they change. |

## Feel

- **Springs, not timers.** Every state change is an interruptible spring. The island grows with a
  little momentum and settles back calmly. Reduce Motion swaps them for cross-fades.
- **Peeks.** A new song or a meeting reminder briefly grows out of the island, then tucks itself away.
- **Hover to open, click to keep it open,** Esc or click away to close.
- **Shortcuts:** ⌃⌥Space island · ⌃⌥N note · ⌃⌥P privacy mode.
- **Privacy mode** hides titles, notes and alerts with one shortcut, for screen sharing.

## Performance

Veylit is built to disappear. Measured on an M1 MacBook Pro:

| | Veylit 1.3 | Veylit 2.0 |
|---|---|---|
| Idle, media playing | 7–11% CPU | **0.1–0.6% CPU** |

How: each part of the app has its own small `@Observable` model, so a view redraws only when
something it shows changes. The waveform runs in Core Animation, so the system draws it, not
the app. The window never resizes. Pointer tracking is event-driven.

## Build

Requires Xcode Command Line Tools (macOS 26 SDK) and CMake.

```sh
./scripts/test.sh     # model tests
./scripts/build.sh    # universal app + DMG → build/Veylit.app, Veylit.dmg
```

No Xcode project. The app compiles with `swiftc` directly.

### Source map

| File | What's in it |
|---|---|
| `src/Design.swift` | Motion springs, colours, the island shape, buttons, slider, waveform |
| `src/Models.swift` | Island, media, system and calendar models; island sizing |
| `src/Island.swift` | The island window, positioning, hover, gestures, full-screen handling |
| `src/IslandViews.swift` | Compact, peek and expanded views, header and tabs |
| `src/Cards.swift` | Now Playing, Focus, Shelf, Note, Up Next and Alerts cards |
| `src/Engines.swift` | Now-playing stream, volume/brightness/battery, calendar |
| `src/LockCards.swift` | Lock-screen widget |
| `src/Live.swift` | Alerts, alarms and notification mirroring |
| `src/Activities.swift` | Focus, note and shelf model; App Intents |
| `src/Settings.swift` | Settings window |
| `src/App.swift` | App lifecycle, menu-bar item, shortcuts, URL actions |

### Developer snapshots

Veylit can render its own island to PNG, which is handy for design work:

```sh
defaults write app.veylit.mac debugURLs -bool YES
open "veylit://debug/demo"
open "veylit://debug/snapshot?mode=expanded&tab=media&path=/tmp/island.png"
```

## Shortcuts app

`veylit://timer`, `veylit://note`, `veylit://shelf`, `veylit://privacy`, `veylit://settings`,
and `veylit://notify?title=…&body=…` (turn this on in Settings → Alerts).

## Honest notes

- Now Playing uses the open-source [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (BSD-3),
  which relies on a private macOS framework. Brightness reading uses DisplayServices.
  The lock-screen card uses a private window layer (reference: [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow), MIT).
  A macOS update can break any of these. Veylit checks and switches the feature off cleanly if so.
- Local builds are ad-hoc signed, not notarised. Pass `VEYLIT_SIGN_IDENTITY` and
  `VEYLIT_NOTARY_PROFILE` to `build.sh` for a Developer ID release.

## Licence

MIT. See [LICENSE](LICENSE). Third-party notices are in [docs/NOTICE.md](docs/NOTICE.md).
