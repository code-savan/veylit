# Changelog

## 2.3.0

- **Anonymous count**: once a day Veylit sends a random, hashed install ID with its version, the
  macOS version and the chip type, so we can see how many Macs use it. Nothing about you or what
  you do. Turn it off in Settings › About. Details in the README under Privacy.

## 2.2.0

**New: Veylit Drop**
- Send files from the island to Windows 10/11 PCs using Windows' built-in **Nearby sharing**, with
  nothing installed on the PC. Windows shows its own Accept/Decline prompt.
- Drag files over the island and it splits into **Shelf** and **Drop**; let go on Drop and pick a PC.
  Also from Finder › Services › *Send with Veylit Drop* and `veylit://drop?path=…`.
- Finds PCs on your network (UDP) and nearby over Bluetooth LE; connects over TCP, or over Bluetooth
  and then moves to Wi-Fi when Windows allows it. It falls back only before the PC has been asked.
- Encrypted end to end (ECDH P-256, AES-128-CBC, HMAC-SHA256). Files stream from disk and are
  never loaded whole into memory.
- Live progress, speed and time left in the island; a progress ring and percentage in the compact
  island; a peek when a send finishes or is declined; Cancel and Retry.
- **Download links** with a QR code for any browser on the same network (expiring, token-protected).
- **Bluetooth file transfer** (OBEX) to paired PCs, labelled as slow.
- Settings › Drop: connection preference, discovery, links, remembered PCs, history, privacy notes.
- Tests: wire formats, crypto checked against OpenSSL, transfers up to 5 GB against a simulated
  Windows receiver, link server, OBEX. See docs/VEYLIT-DROP.md.

**New: automatic updates**
- Veylit checks GitHub once a day, downloads new releases, verifies them against the project's
  Ed25519 update key, and installs them on the next restart (or now, from Settings › About).
- Menu bar: Check for Updates…. Settings › About: update status and two switches.

**Install**
- Homebrew: `brew install --cask code-savan/tap/veylit`.
- Releases are signed with a stable self-made certificate, so macOS keeps Veylit's permissions
  (Bluetooth, Calendar, Accessibility) across updates.

## 2.1.0

**New**
- **AirPods & Bluetooth:** a connect peek with left/right/case battery rings; a Devices card (click
  the battery in the island) with every device's battery and one-click connect/disconnect.
- **Clipboard history:** ⌃⌥V opens a floating glass tray, separate from the island. Cards for text,
  links, colours, images and files with the source app's icon; search, filters, pins, ⌘1–9 quick
  paste, ↩ to paste into the app you were using. Password managers and concealed items are skipped.
- **Automatic privacy:** turns on during screen sharing, presenting, or (optional) when the camera
  is on, and turns off afterwards. Also pauses clipboard history.
- **iPhone Live Activities:** mirrors the activities macOS shows from your iPhone, plus
  `veylit://activity` for Shortcuts. Shown in the compact island, a peek, and the Today card.
- **Island styles:** Notch, Liquid Glass, and Floating, with live previews in Settings.
- **Output picker:** switch where sound plays from Now Playing.

**Design**
- Fewer, clearer tabs: Now Playing, Today, Focus, Shelf, Note. Up Next and Alerts are now **Today**.
- The selected tab shows its name; a status button shows battery and connected headphones.
- The island opens on what matters right now (meeting soon, ride arriving, song playing).
- A spacing grid across every card; content sits in soft "wells" that respond to hover.
- Artwork glow on Now Playing, hover lift on artwork and shelf tiles.
- Settings reorganised into grouped sections with new Devices, Clipboard and Privacy panes.

**Fixed**
- Auto-brightness no longer triggers the brightness HUD; only the brightness keys do.

## 2.0.0: the redesign

A rebuild of the interface and the engine underneath it.

**Design**
- New island shape: flush with the top of the screen and flared like the hardware notch, with
  smooth (continuous) corners. Notchless Macs get a virtual notch in the same place.
- One black surface that morphs between compact, peek and expanded with interruptible springs.
- Compact "wings" either side of the notch: source-app icon + waveform, timer ring + countdown,
  volume/brightness/charging, alarms, pinned task, shelf count.
- Peeks: new songs and alerts grow briefly out of the island, then tuck away.
- Expanded card with a tab bar (Now Playing, Focus, Shelf, Note, Up Next, Alerts), battery, pin
  and settings.
- Now Playing shows album art with the source app's icon as a badge, a waveform tinted to the
  artwork, a scrubber and a volume slider that thicken on hover, and the output device.
- New lock-screen widget: a glass now-playing card with controls, or focus/alarm status.
- New Settings window in the System Settings style.
- New app icon and menu-bar mark.

**New**
- Up Next finds Zoom / Meet / Teams / Webex links and shows a one-click **Join** button.
- Shelf: AirDrop, open, Quick Look, Show in Finder; hover to remove.
- Gentle trackpad haptics on open and skip (can be turned off).
- Two-finger swipe gives rubber-band feedback before skipping a track.

**Fixed**
- Idle CPU while media plays fell from 7–11% to under 1%: granular `@Observable` models, a
  Core Animation waveform, no constant 10 Hz hover polling and no per-second window scans.
- The island no longer drifts: the window never resizes, is anchored to the notch centre (or
  the screen centre), and is re-laid-out on display, wake and space changes.
- Removed the 1-pixel gap above the island.
- Keyboard focus returns to your app after the island closes.
- Full-screen detection runs on app and space changes instead of every second.

## 1.3.0
- Animated playback bars, alarms and alerts, banner mirroring, experimental lock-screen card.

## 1.2.0
- Renamed to Veylit. Media, Focus, Note, Shelf and Next Up activities.
