<p align="center">
  <img src="assets/AppIcon.png" width="128" alt="Veylit icon">
</p>

<h1 align="center">Veylit</h1>

<p align="center"><b>A Dynamic Island for your Mac. Free and open source.</b><br>
Music, focus, files, your day, and AirDrop-style sending to Windows PCs, right where you already look.</p>

<p align="center">
  <a href="https://tryveylit.com"><b>tryveylit.com</b></a> ·
  <a href="https://github.com/code-savan/veylit/releases/latest/download/Veylit.dmg"><b>Download for Mac</b></a> ·
  <a href="#install">Homebrew</a> ·
  <a href="https://selar.com/showlove/veylit?currency=USD">Support</a> ·
  <a href="https://github.com/code-savan/veylit/releases/latest/download/Veylit-Product-Film.mp4">Watch the film in full quality</a>
</p>

<p align="center">
  macOS 14+ · Apple silicon &amp; Intel · Native Swift · ~0% CPU at rest · No accounts, no ads
</p>

https://github.com/user-attachments/assets/1e6be894-4de5-4860-94be-f1f5c67d912d

<p align="center"><sub>The 60-second film, with sound. Press play.</sub></p>

---

Veylit turns the top of your screen into a living island. On a MacBook with a notch it wraps
around the camera. On Macs without one it draws a virtual notch in the same place, so it
always feels like part of the display rather than a window sitting on it.

If you like it, a ⭐ helps other people find it.

## Install

**Download:** grab [Veylit.dmg](https://github.com/code-savan/veylit/releases/latest/download/Veylit.dmg), open it and drag Veylit to Applications.

**Homebrew:**

```sh
brew install --cask code-savan/tap/veylit
```

**First launch:** Veylit is open source and self-signed rather than signed through Apple's paid
developer programme, so macOS asks you to confirm it once:

1. Open Veylit. macOS says it can't check it for malware. Click **Done**.
2. Open **System Settings › Privacy & Security**, scroll down and click **Open Anyway** next to Veylit.
3. Confirm with your password. That's it; it opens normally from then on.

(The Homebrew install skips this step for you; see the tap's caveats.)

> **Help remove this step.** Notarization through Apple costs $99 a year. The goal is **$300**:
> three years of notarized releases, so Veylit opens for everyone without the warning. $99 already
> covers the first year. [Support Veylit](https://selar.com/showlove/veylit?currency=USD)

**Updates are automatic.** Veylit checks GitHub once a day, downloads a new version, verifies it
against the project's Ed25519 update key and installs it the next time it restarts. You can
turn this off or check by hand in **Settings › About**.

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
| **Drop** | Send files to Windows PCs with no app on the PC. Veylit speaks Windows' built-in Nearby sharing, so the PC shows its own Accept button. Drag files to the island, let go on **Drop**, pick the PC. Encrypted, straight over your network (or Bluetooth), with live speed and progress in the island. Also: download links with a QR code for any browser, and Bluetooth file transfer to paired PCs. [How it works](docs/VEYLIT-DROP.md). |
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
./scripts/test.sh     # island + Drop test suites
./scripts/build.sh    # universal app + DMG → build/Veylit.app, Veylit.dmg (+ Veylit.dmg.sig)
```

No Xcode project. The app compiles with `swiftc` directly.

**Signing.** `build.sh` signs with `VEYLIT_SIGN_IDENTITY` (Developer ID) when set, otherwise with
a self-made "Veylit Self-Signed" certificate if it's in your keychain (a stable identity, so macOS
keeps Veylit's permissions across updates), otherwise ad hoc. Releases are signed for the
updater with an Ed25519 key (`scripts/sign_update.swift`); its public half is in `src/Updater.swift`.

### Releasing

1. Bump `CFBundleShortVersionString` / `CFBundleVersion` in `assets/Info.plist` and add a CHANGELOG entry.
2. `./scripts/test.sh && ./scripts/build.sh` (makes `Veylit.dmg` and `Veylit.dmg.sig`).
3. `gh release create vX.Y.Z Veylit.dmg Veylit.dmg.sig --title "…" --notes "…"`. Existing installs pick it up within a day.
4. In [code-savan/homebrew-tap](https://github.com/code-savan/homebrew-tap), update `version` and `sha256` (`shasum -a 256 Veylit.dmg`) in `Casks/veylit.rb`.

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
| `src/DropWire.swift` | Drop: MS-CDP framing, Bond/ValueSet, session crypto, device certificate |
| `src/DropNearShare.swift` | Drop: network discovery, TCP link, CDP session, Nearby sharing sender |
| `src/DropBluetooth.swift` | Drop: Bluetooth LE beacons, RFCOMM link, OBEX Object Push |
| `src/DropServer.swift` | Drop: expiring download links (local HTTP server, QR) |
| `src/DropEngine.swift` | Drop: devices, transport choice, transfers, history |
| `src/DropViews.swift` | Drop: island card, drag targets, compact progress, settings |
| `src/Settings.swift` | Settings window |
| `src/App.swift` | App lifecycle, menu-bar item, shortcuts, URL actions |
| `src/Updater.swift` | Built-in updater: GitHub Releases, Ed25519-verified, swaps the app on restart |
| `src/Stats.swift` | Anonymous daily count (TelemetryDeck), with an off switch |

### Developer snapshots

Veylit can render its own island to PNG, which is handy for design work:

```sh
defaults write app.veylit.mac debugURLs -bool YES
open "veylit://debug/demo"
open "veylit://debug/snapshot?mode=expanded&tab=media&path=/tmp/island.png"
```

## Privacy

Veylit runs on your Mac. Your music, calendar, clipboard, files and devices never leave it.

Two things do go out:

- **Update check**, once a day: a plain request to GitHub's public API for the latest release.
- **Anonymous count**, at most once a day: so we know how many Macs actually run Veylit. It sends
  a random install ID (hashed on your Mac, hashed again by the receiver), the event (`firstLaunch`,
  `updated`, `active`), Veylit's version, the macOS version, the chip type and whether you installed
  with Homebrew. It goes to [TelemetryDeck](https://telemetrydeck.com), which stores no IP addresses.
  The code is all in [`src/Stats.swift`](src/Stats.swift).

Turn the count off in **Settings › About › Count this Mac anonymously**, or run
`defaults write app.veylit.mac shareAnonymousStats -bool NO`.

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
- Drop is an independent Swift implementation of Windows' Nearby sharing protocol (MS-CDP plus
  the NearShare app layer). It's tested end-to-end against a simulated Windows receiver and the
  crypto against OpenSSL, but **not yet against a real Windows PC**. See
  [docs/VEYLIT-DROP.md](docs/VEYLIT-DROP.md) for what's verified and the manual test plan.
  macOS has no Wi-Fi Direct, so the PC must share a network with the Mac or use Bluetooth.
- Releases are self-signed, not notarised by Apple (that needs a paid developer account). macOS
  asks you to confirm Veylit once on first launch. Pass `VEYLIT_SIGN_IDENTITY` and
  `VEYLIT_NOTARY_PROFILE` to `build.sh` for a Developer ID release.

## Licence

MIT. See [LICENSE](LICENSE). Third-party notices are in [docs/NOTICE.md](docs/NOTICE.md).
