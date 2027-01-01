# Veylit: free, open-source Dynamic Island for Mac

Veylit is a free, open-source Dynamic Island for the Mac. It turns the notch at the top of the screen into a live island that shows what's playing, your next meeting, AirPods battery, clipboard history, a focus timer and files, and it can send files to Windows PCs and Android phones with Drop.

## Key facts

- Price: free. No trial, no subscription, no account, no ads.
- License: MIT. All source code is on GitHub: https://github.com/code-savan/veylit
- Requirements: macOS 14 Sonoma or later, on Apple silicon or Intel Macs.
- Download size: about 6 MB.
- Built with native Swift and SwiftUI, with no web views. Uses close to 0% CPU at rest.
- On a MacBook with a notch, the island wraps around the camera. On Macs without a notch, Veylit draws a matching island at the top centre of the screen.
- The island has three states: compact, peek (grows briefly to show something new) and expanded (a card with tabs, opened by hover or click).
- Updates itself: it checks GitHub once a day, verifies each download with the project's Ed25519 key, and installs it when you're away from your Mac or when you quit Veylit.
- Privacy: it hides titles, notes and alerts automatically while the screen is shared or mirrored. The app sends an anonymous daily count (random ID, app and macOS version), which can be turned off in Settings › Privacy & Lock Screen.
- Made by Code Savan (https://x.com/iamcodesavan).

## Features

- Now Playing: album artwork with the source app's icon (Spotify, Music, browsers and others), a live waveform tinted to the artwork, scrubbing, volume and an output picker. Two-finger swipe on the island skips tracks.
- Today: the next meeting from any calendar on the Mac, Google Calendar included, with a countdown and a one-click Join button for Zoom, Google Meet, Microsoft Teams and Webex; alarms; the latest alert; live activities mirrored from an iPhone.
- Drop: sends files from the Mac to Windows 10 and 11 PCs and Android phones with nothing installed on them. See drop-to-windows.md.
- Clipboard history: Control-Option-V opens a panel of everything copied (text, links, colours, images, files). Search, pin and paste with the keyboard. Password-manager items are never saved.
- Floating notes: Control-Option-N opens a small note over any app, full screen too. It can save to Apple Notes.
- Undo: Control-Option-Z reopens the app you just quit, or puts back a file you moved, renamed or put in the Trash.
- Desktops (off by default): see your desktops in the island, and drop a window on the notch to move it to another one.
- Living light: a soft light round the screen when the Mac is plugged in, headphones connect or the battery is low.
- AirPods and Bluetooth: left, right and case battery when AirPods connect, and every device's battery in one place.
- Lock screen: a glass music player under the clock, tinted by the album artwork.
- Focus: timed sessions with a progress ring in the menu bar.
- Shelf: drop files on the island to keep them handy without moving the originals.
- Pets (off by default): a cat, dog, wolf, parrot, bunny or penguin that lives in the notch, each with its own behaviour.
- HUDs: volume, brightness and charging shown in the island.
- Styles: Notch (black, flush), Liquid Glass, and Floating.

## Compared with other notch apps

Veylit does the same kind of job as Alcove, NotchNook and boring.notch: Now Playing controls, HUDs, a file shelf and lock screen widgets in the notch. The difference is that Veylit is completely free and open source under the MIT license, and it adds Drop for sending files to Windows PCs and Android phones.

Source: https://www.tryveylit.com/ (page text, FAQ and JSON-LD) and https://www.tryveylit.com/llms-full.txt
