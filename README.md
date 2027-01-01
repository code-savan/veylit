<p align="center">
  <img src="assets/AppIcon.png" width="128" alt="Veylit icon">
</p>

<h1 align="center">Veylit</h1>

<p align="center"><b>A Dynamic Island for your Mac. Free and open source.</b><br>
Music, focus, files, your day, and AirDrop-style sending to Windows PCs and Android phones, right where you already look.</p>

<p align="center">
  <a href="https://tryveylit.com"><b>tryveylit.com</b></a> ·
  <a href="https://github.com/code-savan/veylit/releases/latest/download/Veylit.dmg"><b>Download for Mac</b></a> ·
  <a href="#install">Homebrew</a> ·
  <a href="https://www.tryveylit.com/support">Support</a> ·
  <a href="https://github.com/code-savan/veylit/releases/download/v2.2.0/Veylit-Product-Film.mp4">Watch the film in full quality</a>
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
> covers the first year. [Support Veylit](https://www.tryveylit.com/support)

**Updates are automatic.** Veylit checks GitHub once a day, downloads a new version, verifies it
against the project's Ed25519 update key and installs it when you're away from your Mac (or when you quit Veylit). You can
turn this off or check by hand in **Settings › About**. Versions 2.2 to 2.5 had a bug that stopped updates installing, so if you're on one of
those, download the latest version once by hand.

## What it does

A new install starts simple: Focus, Clipboard, Shelf and Undo. **Now Playing**, **Today**, **Drop** and
**Notes** are a switch away, each at the top of its own page in Settings. Updating keeps what you had, and
**Settings › General › Reset Settings** goes back to the simple island without touching what you've saved.

| | |
|---|---|
| **Now Playing** | Album art with the source app's badge (Spotify, Music, Chrome, VLC…), a live waveform tinted to the artwork, scrubbing, volume, and a Control Center-style output picker. Two-finger swipe to skip. Point at the sound bars to pause without opening the island. Click the artwork or the title to go to what's playing: the app, or the very tab in Chrome and Safari. Everything else that's playing is listed below: click one to bring it up. Spotify and Music can be paused right there; for other apps macOS only allows it in the app itself, so they get a button that opens them. In Settings → Now Playing, keep the bars still in browsers, hide them everywhere, or hide browser playback in the compact island. |
| **Today** | Your next meeting, from any calendar on your Mac (Google Calendar too), with a countdown and a one-click **Join** (Zoom, Meet, Teams, Webex), iPhone Live Activities, alarms and the latest alert, all in one place. |
| **iPhone Live Activities** | Rides, deliveries and scores that macOS shows from your iPhone appear in the island. Shortcuts can push their own with `veylit://activity`. |
| **AirPods & Bluetooth** | Connect your AirPods and the island shows left, right and case battery rings. Click the battery for every device, with one-click connect. |
| **Clipboard history** | ⌃⌥V opens everything you copied in the last 24 hours (or 7 or 30 days): rest the pointer on a copy to see it in full, click to copy it again. Videos play, websites show their first screen, files and colours open up. Type to search, ↩ to paste, ⌘P to pin. It can also remember the page or file each copy came from (Settings › Clipboard & Undo): ⌥↩ pastes it with its source, ⌥⇧↩ pastes a rough reference, ⌘O goes back there. The **Clipboard** tab in the island shows the latest ones: click one to copy it, or Paste to put it in the app you're in. Turn the tab off in Settings › Clipboard & Undo. Drag the window anywhere; click outside to close it. |
| **Undo** | Close an app or move, rename or trash a file by mistake? ⌃⌥Z brings it back, or pick it in the Undo tab. |
| **Automatic privacy** | Screen sharing, presenting or (optionally) your camera turns Privacy on by itself, so titles, notes and clips stay hidden, then turns it off afterwards. |
| **Lock Screen** | A glass now-playing card on the lock screen with play/pause and skip, or your focus timer or alarm when nothing's playing. |
| **Focus** | A short task list with due dates. Press ▶ on a task and the time spent goes to it, over as many sessions as it takes. 15/25/50-minute or custom sessions with a progress ring in the menu bar, pause, +5 min, and optional keep-awake. |
| **Drop** | Send files to Windows PCs and Android phones with nothing to install on them. Veylit speaks Windows' built-in Nearby sharing and Android's built-in Quick Share. Drag files to the island, let go on **Drop**, then pick the PC, or choose **Android phone** and scan the code with its camera. Encrypted, straight over your network (or Bluetooth to a PC), with live speed and progress in the island. Also: download links with a QR code for any browser, and Bluetooth file transfer to paired PCs. [How it works](docs/VEYLIT-DROP.md). |
| **Desktops** | Your desktops as a grid, with the windows on each and, if you like, a small picture. Click one to go there, or drag a window to the notch and hold it over a desktop to take it along. Off until you turn it on in Settings › Island. |
| **Shelf** | Drop files on the island and pick them up anywhere. Their icons stay beside the notch until you take them. Preview, open, AirDrop. Originals never move. |
| **Floating note** | ⌃⌥N opens a small note over anything, full-screen apps too. Type or paste a picture. It can save to Apple Notes, and a side panel opens your existing notes. |
| **HUDs** | Volume, brightness and charging appear in the island as they change. |

**Three styles:** *Notch* (black and flush, like the camera housing), *Liquid Glass* (black at rest, glass when open) and *Floating* (a glass capsule that hovers below the edge).

## Feel

- **Springs, not timers.** Every state change is an interruptible spring. The island grows with a
  little momentum and settles back calmly. Reduce Motion swaps them for cross-fades.
- **Peeks.** A new song or a meeting reminder briefly grows out of the island, then tucks itself away. A song sits either side of the notch when the tabs do.
- **Copy something, or bring it back with Undo,** and it shows beside the notch for two seconds with a quiet pulse
  of light: green going in, amber coming out, and blue for files left on the Shelf. Turn it off in Settings › Island › Living light.
- **Hover to open, click to keep it open,** Esc or click away to close. It opens on whatever matters
  right now: the meeting about to start, the ride arriving, the song playing.
- **Pets.** Pick a cat, dog, wolf, parrot, bunny or penguin in Settings, Island. Each one crosses the notch
  in its own way, keeps its own habits, and curls up when you're away. Off until you choose one.
- **Shortcuts:** ⌃⌥Space island · ⌃⌥V clipboard · ⌃⌥Z undo · ⌃⌥N note · ⌃⌥P privacy mode. **Shortcuts and Gestures** in the island's … menu lists them all.
- **Privacy mode** hides titles, notes and alerts with one shortcut, for screen sharing. In the list of what's playing, only app names stay.
- **Now Playing comes first** in the tabs when something is playing as you open the island. Tabs never move while it's open.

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

Want to help? See [CONTRIBUTING.md](CONTRIBUTING.md).

**Signing.** `build.sh` signs with `VEYLIT_SIGN_IDENTITY` (Developer ID) when set, otherwise with
a self-made "Veylit Self-Signed" certificate if it's in your keychain (a stable identity, so macOS
keeps Veylit's permissions across updates), otherwise ad hoc. Releases are signed for the
updater with an Ed25519 key (`scripts/sign_update.swift`); its public half is in `src/Updater.swift`.

### Releasing

1. Bump `CFBundleShortVersionString` / `CFBundleVersion` in `assets/Info.plist` and add a CHANGELOG entry.
2. `./scripts/test.sh && ./scripts/build.sh` (makes `Veylit.dmg` and `Veylit.dmg.sig`).
3. `gh release create vX.Y.Z Veylit.dmg Veylit.dmg.sig --title "…" --notes "…"`. Installs on 2.5.1 or later pick it up within a day (2.5 and older download updates but never install them).
4. In [code-savan/homebrew-tap](https://github.com/code-savan/homebrew-tap), update `version` and `sha256` (`shasum -a 256 Veylit.dmg`) in `Casks/veylit.rb`.
5. Set the version, news line and features in `site/release.js`, then run `python3 scripts/site-seo.py`. Every page reads that one file.

### The website

`site/` is plain HTML with no build step. `site/release.js` holds the version, the download size, the news
line at the top and the feature card behind the version number. After any change in `site/`, run
`python3 scripts/site-seo.py`: it copies the version into the parts search engines read, builds the FAQ data
from the FAQ on the page, and rebuilds `site/sitemap.xml`. It stops if the app and the site disagree on the version.

`site/device.js` runs first and takes the download buttons away on anything that isn't a Mac, so the download count
is real Macs only. `site/support.json` holds the amount raised.

The clips in `site/media/features/` are the welcome tour's own scenes, drawn by the app: a debug build writes
their frames with `veylit://tourframes` (see `src/TourFrame.swift`), and ffmpeg turns those into video.

### Source map

| File | What's in it |
|---|---|
| `src/Design.swift` | Motion springs, colours, the island shape, buttons, slider, waveform |
| `src/Models.swift` | Island, media, system and calendar models; island sizing |
| `src/Island.swift` | The island window, positioning, hover, gestures, full-screen handling |
| `src/StillSpace.swift` | Keeps the island still while desktops slide past |
| `src/IslandViews.swift` | Compact, peek and expanded views, header and tabs |
| `src/Pets.swift`, `PetArt.swift` | The notch pets: how each one behaves, and how it's drawn |
| `src/Cards.swift` | Now Playing, Today and Shelf cards |
| `src/Players.swift`, `helper/` | Every app that's playing, as a list to pick from, and the helper that reads it |
| `src/PlayingTab.swift`, `SiteIcon.swift` | The browser tab that's playing: opening it, and its site's icon |
| `src/StillPlaying.swift` | A film that carries on behind a paused video in the same browser |
| `src/Devices.swift` | AirPods and Bluetooth devices, battery rings, Devices card |
| `src/Clipboard.swift`, `ClipboardBoard.swift` | Clipboard history, its window and keyboard handling |
| `src/FocusTasks.swift`, `FocusViews.swift` | Tasks, the time spent on them, and the Focus card |
| `src/ClipsCard.swift` | The Clipboard tab in the island |
| `src/ClipSource.swift`, `ClipLook.swift` | Where a copy came from, and pasting it with its source |
| `src/Notes.swift`, `NoteWindow.swift` | Floating notes, saving to Apple Notes, the note window |
| `src/Spaces.swift`, `SpaceMap.swift`, `SpacePictures.swift`, `WindowDrag.swift` | The Desktops tab: reading and changing desktops, its card, pictures, carrying windows |
| `src/Privacy.swift` | Automatic privacy mode |
| `src/IPhoneActivities.swift` | iPhone Live Activities bridge |
| `src/AudioOutputs.swift` | Output device list and switching |
| `src/Engines.swift` | Now-playing stream, volume/brightness/battery, calendar |
| `src/LockCards.swift` | Lock-screen widget |
| `src/Live.swift` | Alerts, alarms, live activities and notification mirroring |
| `src/Banners.swift` | Tells real notifications apart from desktop widgets, and announces each one once |
| `src/Activities.swift` | Focus, note and shelf model; App Intents |
| `src/DropWire.swift` | Drop: MS-CDP framing, Bond/ValueSet, session crypto, device certificate |
| `src/DropNearShare.swift` | Drop: network discovery, TCP link, CDP session, Nearby sharing sender |
| `src/DropQuickShareWire.swift` | Drop: Quick Share messages, UKEY2 key exchange, encryption, adverts, QR invites |
| `src/DropQuickShare.swift` | Drop: finds Android phones (Bonjour) and sends to them |
| `src/DropBluetooth.swift` | Drop: Bluetooth LE beacons, RFCOMM link, OBEX Object Push |
| `src/DropServer.swift` | Drop: expiring download links (local HTTP server, QR) |
| `src/DropEngine.swift` | Drop: devices, transport choice, transfers, history |
| `src/DropViews.swift` | Drop: island card, drag targets, compact progress, settings |
| `src/Settings.swift` | Settings window |
| `src/Modules.swift`, `Preferences.swift` | The parts you switch on or off, and what Reset Settings puts back |
| `src/App.swift` | App lifecycle, menu-bar item, shortcuts, URL actions |
| `src/Updater.swift` | Built-in updater: GitHub Releases, Ed25519-verified, swaps the app while you're away or on quit |
| `src/Stats.swift` | Anonymous daily count (TelemetryDeck), with an off switch |

### Developer snapshots

Veylit can render its own island to PNG, which is handy for design work:

```sh
defaults write app.veylit.mac debugURLs -bool YES
open "veylit://debug/demo"
open "veylit://debug/snapshot?mode=expanded&tab=media&path=/tmp/island.png"
```

## Privacy

Veylit runs on your Mac. Your music, calendar, clipboard history, files and devices are never uploaded.

Four things do go out:

- **Link previews**, when you select a copied link in the clipboard window: Veylit visits that link to show
  the page or play a few seconds of the video, so the site sees a visit from your Mac. It uses a throwaway
  session with no cookies or sign-ins, and waits for your click on links that look private (sign-in, reset,
  invites, long codes). Turn it off in **Settings › Clipboard › Preview copied links**.
- **Site icons**, when something plays in Chrome or Safari and macOS already lets Veylit control that browser
  (it asks the first time you click a song): Veylit finds the tab by its title, then asks the site's home page
  for its icon, without cookies. The page you're on is never sent, and private tabs in Chrome are skipped.
  Safari doesn't say which tabs are private.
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
- Sending to Android is an independent implementation of Google's Quick Share protocol. It's tested
  against Google's own receiver on an Android 17 emulator, and has sent a file to a Samsung Galaxy
  S22 Ultra. Other phones are still untested. macOS can't send the Bluetooth signal that wakes Quick Share, so the phone scans
  a code or opens its Receive screen, and it must share a Wi-Fi network with the Mac.
- Releases are self-signed, not notarised by Apple (that needs a paid developer account). macOS
  asks you to confirm Veylit once on first launch. Pass `VEYLIT_SIGN_IDENTITY` and
  `VEYLIT_NOTARY_PROFILE` to `build.sh` for a Developer ID release.

## Licence

MIT. See [LICENSE](LICENSE). Third-party notices are in [docs/NOTICE.md](docs/NOTICE.md).
