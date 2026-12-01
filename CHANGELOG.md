# Changelog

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
