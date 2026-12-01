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
| **Now Playing** | Album art with the source app's badge (Spotify, Music, Chrome, VLC…), a live waveform tinted to the artwork, scrubbing, volume, and a Control Center-style output picker. Two-finger swipe to skip. |
| **Today** | Your next meeting with a countdown and a one-click **Join** (Zoom, Meet, Teams, Webex), iPhone Live Activities, alarms and the latest alert, all in one place. |
| **iPhone Live Activities** | Rides, deliveries and scores that macOS shows from your iPhone appear in the island. Shortcuts can push their own with `veylit://activity`. |
| **AirPods & Bluetooth** | Connect your AirPods and the island shows left, right and case battery rings. Click the battery for every device, with one-click connect. |
| **Clipboard history** | ⌃⌥V opens a floating glass tray of everything you've copied: text, links, colours, images, files. Arrow keys, ↩ to paste, type to search, ⌘P to pin. |
| **Automatic privacy** | Screen sharing, presenting or (optionally) your camera turns Privacy on by itself, so titles, notes and clips stay hidden, then turns it off afterwards. |
| **Lock Screen** | A glass now-playing card on the lock screen with play/pause and skip, or your focus timer or alarm when nothing's playing. |
| **Focus** | 15/25/50-minute or custom sessions with a progress ring in the menu bar, pause, +5 min, and optional keep-awake. |
| **Shelf** | Drop files on the island and pick them up anywhere. Preview, open, AirDrop. Originals never move. |
| **Quick Note** | One always-saved note. Pin its first line to the island as today's task. |
| **HUDs** | Volume, brightness and charging appear in the island as they change. |

**Three styles:** *Notch* (black and flush, like the camera housing), *Liquid Glass* (black at rest, glass when open) and *Floating* (a glass capsule that hovers below the edge).

## Feel

- **Springs, not timers.** Every state change is an interruptible spring. The island grows with a
  little momentum and settles back calmly. Reduce Motion swaps them for cross-fades.
- **Peeks.** A new song or a meeting reminder briefly grows out of the island, then tucks itself away.
- **Hover to open, click to keep it open,** Esc or click away to close. It opens on whatever matters
  right now: the meeting about to start, the ride arriving, the song playing.
- **Shortcuts:** ⌃⌥Space island · ⌃⌥V clipboard · ⌃⌥N note · ⌃⌥P privacy mode.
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
| `src/Cards.swift` | Now Playing, Today, Focus, Shelf and Note cards |
| `src/Devices.swift` | AirPods and Bluetooth devices, battery rings, Devices card |
| `src/Clipboard.swift` | Clipboard history, the floating tray and its keyboard handling |
| `src/Privacy.swift` | Automatic privacy mode |
| `src/IPhoneActivities.swift` | iPhone Live Activities bridge |
| `src/AudioOutputs.swift` | Output device list and switching |
| `src/Engines.swift` | Now-playing stream, volume/brightness/battery, calendar |
| `src/LockCards.swift` | Lock-screen widget |
| `src/Live.swift` | Alerts, alarms, live activities and notification mirroring |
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

`veylit://timer`, `veylit://note`, `veylit://shelf`, `veylit://clipboard`, `veylit://privacy`, `veylit://settings`.
With Settings → Today & Alerts → *Allow Shortcuts* on:
`veylit://notify?title=…&body=…` and `veylit://activity?id=…&app=…&title=…&detail=…&progress=0.5` (add `&end=1` to finish).

## Honest notes

- Now Playing uses the open-source [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (BSD-3),
  which relies on a private macOS framework. Brightness reading uses DisplayServices.
  The lock-screen card uses a private window layer (reference: [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow), MIT).
  A macOS update can break any of these. Veylit checks and switches the feature off cleanly if so.
- iPhone Live Activities are read from what macOS shows in the menu bar via Accessibility; there's no
  public API. Screen-share detection covers macOS Screen Sharing and Zoom/Webex/Teams shares;
  sharing from a browser tab may not be detected.
- Bluetooth battery levels come from what each device reports; some headphones don't report one.
- Local builds are ad-hoc signed, not notarised. Pass `VEYLIT_SIGN_IDENTITY` and
  `VEYLIT_NOTARY_PROFILE` to `build.sh` for a Developer ID release.

## Licence

MIT. See [LICENSE](LICENSE). Third-party notices are in [docs/NOTICE.md](docs/NOTICE.md).
