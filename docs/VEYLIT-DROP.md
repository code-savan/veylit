# Veylit Drop

AirDrop-style sending from a Mac to Windows PCs. **Nothing to install on the PC.** Veylit speaks Windows' own *Nearby sharing* protocol, so the PC shows its normal "Accept / Decline" notification and saves to Downloads.

Drag files onto the island and let go on **Drop** (the right half). Pick the PC. Accept on the PC. You can also right-click files in Finder › Services › **Send with Veylit Drop**, or open `veylit://drop?path=/path/to/file`.

---

## 1. What was investigated, and what is possible on macOS

| Question | Finding |
|---|---|
| What powers Windows Nearby sharing? | MS-CDP (Connected Devices Platform, published by Microsoft under the Open Specifications Promise) plus an app on top of it called `NearSharePlatform`. Its messages are Bond-encoded `ValueSet`s. That app layer isn't in the spec; it's known from the open-source *nearby-sharing* project. |
| Reference implementations | [nearby-sharing/android](https://github.com/nearby-sharing/android) (v1.11.2, Nov 2026, maintained), [nearby-sharing/cli](https://github.com/nearby-sharing/cli) (sends over TCP only) and [nearby-sharing/linux](https://github.com/nearby-sharing/linux) (work in progress). All are C#/.NET and **GPL-3.0**. |
| License | Veylit is MIT, so no GPL code is linked or copied. Veylit Drop is an independent Swift implementation written from the MS-CDP spec and the observed protocol facts (byte layouts and message order aren't copyrightable). Shipping a .NET runtime was rejected: about 70 MB, GPL contamination if linked, and slower. |
| Discovery over the network | **Works on macOS.** UDP broadcast "presence request" to port 5050; Windows replies with its name and device type. Veylit sends to every interface's subnet broadcast as well as 255.255.255.255, because some networks (iPhone hotspots, for example) reject the limited broadcast. |
| Discovery over Bluetooth | **Works on macOS.** With Nearby sharing on, Windows advertises a Bluetooth LE beacon (Microsoft, company ID 0x0006). CoreBluetooth hides addresses, but this beacon carries the PC's Bluetooth address inside its payload, so the Mac can still reach it. |
| Connection | TCP 5040 on the network. Bluetooth RFCOMM (service `c7f94713-…`) through IOBluetooth; over Bluetooth, Veylit asks Windows to *upgrade* the session to TCP so the data goes over Wi-Fi/Ethernet. |
| Wi-Fi Direct | **Not possible.** macOS has no public Wi-Fi Direct API (Apple uses its own AWDL), so the PC-to-Mac Wi-Fi Direct path Windows can use with other PCs is out of reach. PCs must share a network with the Mac, or fall back to Bluetooth. |
| Native accept prompt | Yes. Windows shows its own "*Mac* wants to share…" notification. Veylit can't skip or fake it. |
| Encryption | ECDH P-256 key exchange → AES-128-CBC with per-message IVs + HMAC-SHA256, plus certificate-bound signatures. Implemented with CryptoKit and CommonCrypto, so it's hardware accelerated. |
| Bluetooth file transfer (OBEX Object Push) | Works for PCs already **paired** with the Mac. Windows only accepts while *Bluetooth › Send or receive files › Receive files* is open. Bluetooth speed: roughly 0.1–0.3 MB/s. |
| Share menu (`NSSharingService`) | A Share extension needs an Xcode app-extension target and a signed bundle; Veylit builds with `swiftc`. Instead, Veylit registers a **Services** item ("Send with Veylit Drop"). It appears in Finder's right-click menu and needs no extension. |
| Private APIs | None for Drop. |

**The one thing this build has not been tested against: a real Windows PC.** The Mac used for development was on an iPhone hotspot with no PC present. The paired PC (*DESKTOP-F5TIIOQ*) was off or out of range (an SDP query timed out). See §6 for exactly what is and isn't verified, and §7 for the manual test plan.

## 2. Architecture

```
Island (DropViews.swift)            DropCard · DeviceTile · TransferRow · LinkPanel · DragTargets · compact ring · peek · DropPane (Settings)
        │
DropModel (DropEngine.swift)        discovery on demand · device merging · transport order · transfer queue · progress sampling (12 Hz) · history · remembered PCs
        │
 ┌──────┴──────────────┬───────────────────────────┬──────────────────────────┐
 Nearby sharing        Bluetooth                   Download link
 DropNearShare.swift   DropBluetooth.swift         DropServer.swift
 CDPLANDiscovery       CDPBeaconScanner (BLE)      DropLinkServer (HTTP/1.1, Network.framework)
 TCPLink               RFCOMMLink (IOBluetooth)
 CDPClientSession  ←── upgrade RFCOMM → TCP
 NearShareSender       OBEXPushClient
        │
 DropWire.swift        CDP header · Bond compact binary · ValueSet · CDPCryptor · CDPIdentity (X.509 DER) · SafeName
```

* **One session per transfer**, on its own serial queue. Windows *pulls* each file in blobs (`FetchDataRequest`); Veylit answers each one with `pread` straight from disk into the response, so **files are never loaded into memory** (a 5 GB send adds about 1 MB to the footprint).
* **Transport order (Automatic):** network (TCP) → Bluetooth with an upgrade to TCP. Veylit falls back only if the PC couldn't be reached at all, **never after the person on the PC has been asked**. OBEX and download links need a step on the PC, so they're used only when picked (right-click a PC for "Send via…", or the Link tile).
* **Folders** are packaged with `ditto` into a temporary `.zip` (permissions 0700, deleted afterwards), because Nearby sharing carries only files.
* **Names**: illegal Windows characters and reserved names (`CON`, `NUL`…) are replaced, paths are stripped, duplicates become `name (2).ext`, and Unicode is kept.
* **Discovery** runs only while the Drop tab is open, while files are being dragged over the island, or for 45 s after staging. The radio is quiet otherwise.

## 3. Compatibility

| Transport | Needs on the PC | Needs on the Mac | Speed |
|---|---|---|---|
| Nearby sharing over the network | Windows 10 1803+ or Windows 11; Nearby sharing set to **Everyone nearby**; same LAN as the Mac; the network set to **Private** (the Connected Devices Platform firewall rule is off on Public networks) | Local Network permission | Network-bound; see §5 |
| Nearby sharing over Bluetooth | As above, plus Bluetooth on | Bluetooth permission | Bluetooth speed, unless Windows accepts the upgrade to TCP (then network speed) |
| Bluetooth file transfer (OBEX) | Paired with the Mac; "Receive files" open | Bluetooth permission | Approx. 0.1–0.3 MB/s |
| Download link | Any browser on the same network | Incoming connections allowed if the macOS firewall is on | Network-bound (2.9 GB/s served on loopback) |

* **Not supported:** devices on different networks with Bluetooth off; Wi-Fi Direct; Nearby sharing set to "My devices only" (that needs a Microsoft-account trust relationship); networks with client isolation (guest Wi-Fi often blocks device-to-device traffic).
* Intel and Apple Silicon: the app is built universal (`lipo`), and there is no architecture-specific code. Tests ran on Apple Silicon only.
* macOS 14+ (Veylit's deployment target). Developed and tested on macOS 26.6.

## 4. Security and privacy

* **Consent:** Windows asks the person at the PC; nothing transfers before they accept. On the Mac, sending always starts from a deliberate drop or click.
* **Encryption:** everything after the key exchange is AES-128-CBC with a per-message IV derived from the session keys, and HMAC-SHA256 over the header and ciphertext, checked in constant time. Unencrypted messages after the key exchange are rejected.
* **Authentication:** each side signs SHA-256(host nonce ‖ client nonce ‖ its certificate). Veylit verifies Windows' signature against the certificate it presented. There is no PKI, so like Windows' own "Everyone nearby" mode this is trust-on-first-use: Veylit remembers each PC's certificate fingerprint and notes in History if it changes.
* **Identity:** a fresh P-256 device certificate is generated each launch, kept in memory and never stored, so PCs can't track the Mac across launches. Veylit identifies as an Apple tablet (CDP device type 7), because MS-CDP has no Mac type.
* **Untrusted input:** every length is bounds-checked; Windows can only request blobs inside the files that were offered (index and range are checked, max 16 MB per request); Bond decoding has depth and size limits.
* **Download links:** a 128-bit random token in the URL (compared in constant time); files are served by index only, never by path (traversal → 404); GET/HEAD only; expiry stops new downloads (running ones finish) and shuts the server down; at most 16 connections; `Content-Security-Policy`, `nosniff`, `no-store` and `no-referrer` headers; HTML is escaped. Links are **plain HTTP**: someone on the same network who sees the traffic could read it. The UI and Settings say so.
* **Storage:** history and remembered PCs live in `~/Library/Application Support/Veylit/Drop/drop.json` (directory 0700, file 0600). No analytics; nothing leaves the Mac except to the PC you chose.
* **Distribution:** `NSLocalNetworkUsageDescription` and `NSBluetoothAlwaysUsageDescription` are in Info.plist. Veylit isn't sandboxed. If it ever is, it will need `com.apple.security.network.client`, `network.server` and `device.bluetooth`. Notarization works as for the rest of Veylit (`VEYLIT_SIGN_IDENTITY`, `VEYLIT_NOTARY_PROFILE`). Ad-hoc builds lose the Bluetooth permission on every rebuild (TCC is tied to the signature), so use a stable signing identity for daily use.

## 5. Benchmarks (measured, not estimated)

All numbers are from `scripts/test.sh` on an Apple Silicon Mac running macOS 26.6, sending over **loopback** to the simulated Windows receiver (see §6). Loopback has no network latency, so these show Veylit's own ceiling, not Wi-Fi speed.

| Test | Result |
|---|---|
| 1 MB / 10 MB / 100 MB / 1 GB, Nearby sharing, Windows-style 100 KB blobs, one at a time | byte-identical; 68 / 199 / 222 / 213 MB/s |
| 1 GB, sender measured alone (receiver in a separate process) | 203 MB/s, **47 % of one core**, memory **+0 MB** |
| 5 GB, sender alone (`VEYLIT_DROP_BIG=1`) | byte-identical, 213 MB/s, 48 % of one core, memory **+1 MB** |
| 50 MB with 4 × 256 KB requests in flight | 513 MB/s |
| 3.54 GB through the **real app UI** to the simulated PC | byte-identical; 112–167 MB/s shown live in the island |
| Download link, 1 GB (curl) | 2.9 GB/s |

**What this means for real transfers:** Windows pulls about 100 KB at a time and waits for each blob before asking for the next (the reference receiver does exactly that; Windows' real request size and pipelining are still to be measured). So on a real network, throughput ≈ blob size ÷ round-trip time. On good 5 GHz Wi-Fi (2–4 ms) that's roughly 25–50 MB/s; on Ethernet more; on busy 2.4 GHz less. Veylit adds about 0.5 ms per blob, so the link, not the Mac, is the limit. Bluetooth-only sessions are about 100× slower and are labelled **Bluetooth · slow** in the UI.

## 6. Tests

`scripts/test.sh` builds and runs both suites (the island tests, unchanged, and Drop):

* **Wire formats:** Bond field headers, varints, zig-zag, UTF-16 strings and a whole ValueSet checked byte-for-byte against the Bond spec; .NET GUID layout; CDP header; presence request bytes; presence response parsing; framing across reads.
* **Crypto, checked against OpenSSL as an independent oracle:** IV derivation (AES-ECB), AES-128-CBC body and HMAC-SHA256 all match OpenSSL output; tamper rejection; the padding rule (no padding block when already aligned); ECDH agreement and off-curve rejection; the X.509 certificate parses and its self-signature verifies in OpenSSL; thumbprint signatures are bound to both nonces and the certificate.
* **End to end:** a *simulated Windows PC* (host side of MS-CDP + NearShare over real TCP sockets, following the reference receiver's behaviour). It covers 1 MB, 10 MB, 100 MB and 1 GB files (5 GB opt-in); five files with Unicode and duplicate names; an empty file; pipelined requests; decline; nobody answering (timeout); cancel mid-transfer (the PC receives CancelTransfer); the connection dropping mid-transfer; a closed port; reads outside the file.
* **Download link:** token, 404s, traversal, unknown index, POST 405, Range 206/416, HEAD, UTF-8 `Content-Disposition`, 2 MB and 1 GB downloads byte-identical, download events, stop, expiry.
* **OBEX:** Connect, Name (UTF-16BE) and Length packets; a push to a mock OBEX server that is byte-identical with the right name and length; packets within the receiver's maximum size; Forbidden → Declined.

**Limits of this testing:** the simulated PC and Veylit share the same CDP primitives, so a mistake made identically on both sides wouldn't show up. That risk is reduced by the OpenSSL cross-checks and hand-built byte vectors, but only a real Windows PC can confirm interoperability (§7). Bluetooth RFCOMM and the BLE beacon path compile and run, but haven't touched real Windows hardware.

## 7. Manual test plan (needs a Windows PC)

Setup: Windows 11 (and Windows 10 22H2 if available); Settings › System › Nearby sharing › **Everyone nearby**; the PC on the Mac's Wi-Fi with the network profile **Private**. On the Mac: `defaults write app.veylit.mac debugURLs -bool YES`.

1. **Discovery (network):** open the Drop tab. The PC should appear with a blue Wi-Fi badge within 3 s. If not: `sudo tcpdump -i en0 udp port 5050` and look for replies from the PC.
2. **First transfer:** drop a 1 MB image on Drop, click the PC. Expect "Waiting for … to accept", then Windows' toast. Accept, and check the file in Downloads with the same SHA-256 (`shasum -a 256` on the Mac, `Get-FileHash` on the PC).
3. **Sizes and speed:** 10 MB, 100 MB, 1 GB, 5 GB. Note the speed in History (Settings › Drop). Compare with AirDrop between two Macs on the same Wi-Fi.
4. **Names:** `Résumé – 2026 ✓.pdf`, `日本語.txt`, two files both named `notes.txt`, a folder (arrives as `.zip`).
5. **Decline** on the PC: "… declined", with a Retry button.
6. **Cancel** mid-transfer on the Mac: Windows should show the transfer as cancelled.
7. **PC goes offline mid-transfer** (turn off its Wi-Fi): the island shows an error within ~10 s and offers Retry.
8. **Firewall:** set the PC's network to Public. Expect no discovery; the Link tile still works if the browser can reach the Mac.
9. **Bluetooth discovery:** Mac on a different network from the PC, Bluetooth on both. The PC should appear with the Bluetooth badge. Send 10 MB and watch the badge: it should switch to **Wi-Fi** if Windows accepts the upgrade; otherwise it stays **Bluetooth · slow**.
10. **Paired OBEX:** pair the PC with the Mac. On the PC open *Send or receive files › Receive files*. Right-click the PC tile › Send via Bluetooth file transfer.
11. **Link:** click the Link tile, open the URL (or scan the QR) on the PC and download. Try a wrong token, then wait for the link to expire.
12. **Diagnostics:** `open "veylit://debug/drop?probe=/tmp/bt.txt"` lists each paired PC's Bluetooth services and whether the Nearby sharing (CDP) and Object Push services are present.

If step 2 fails at the protocol level, the most likely suspects (where Veylit follows the reference implementation rather than a spec) are: the device type (7) or DeviceInfo JSON, the CorrelationVector format, and replies reusing the received header. Capture the session with `tcpdump -w drop.pcap port 5040` and compare with the nearby-sharing Android app talking to the same PC.

## 8. Build

```sh
./scripts/build.sh         # universal Veylit.app + Veylit.dmg
./scripts/test.sh          # island + Drop suites (VEYLIT_DROP_BIG=1 adds the 5 GB run)
```

For development, a receiver you can send to without a PC:

```sh
# build tests/DropTests.swift (see scripts/test.sh), then:
./DropTests --simulate-pc ~/Downloads/inbox        # prints PORT n
open "veylit://debug/drop?host=127.0.0.1&port=n&name=TEST-PC&paths=/path/file"
```
