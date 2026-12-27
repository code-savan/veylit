# Veylit for Windows · Preview 2

A native Windows version of the island for the primary display. Supports Windows 11 and Windows 10 version 2004 or newer on x64 and ARM64. The portable app includes .NET. No administrator access or developer tools are needed.

[Download for Intel or AMD](https://github.com/aritradutta-dev/veylit/releases/download/windows-v0.2.0-preview.2/Veylit-win-x64.exe) · [Download for ARM64](https://github.com/aritradutta-dev/veylit/releases/download/windows-v0.2.0-preview.2/Veylit-win-arm64.exe) · [Release notes and checksums](https://github.com/aritradutta-dev/veylit/releases/tag/windows-v0.2.0-preview.2)

## Install from PowerShell

You can also download and run the right build from Windows Terminal using the PowerShell profile. This saves the app under your Windows account. Quit an existing copy from the tray first.

```powershell
$arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'x64' }
$base = 'https://github.com/aritradutta-dev/veylit/releases/download/windows-v0.2.0-preview.2'
$dir = Join-Path $env:LOCALAPPDATA 'Veylit'
New-Item -ItemType Directory -Force $dir | Out-Null
$file = Join-Path $dir 'Veylit.exe'
curl.exe -fL "$base/Veylit-win-$arch.exe" -o "$file.download"
if ($LASTEXITCODE -ne 0) { throw 'Download failed' }
$expected = (Invoke-RestMethod "$base/SHA256SUMS.txt") -split '\r?\n' | Where-Object { $_.EndsWith("  Veylit-win-$arch.exe") }
if (!$expected -or (Get-FileHash "$file.download").Hash -ne $expected.Split(' ')[0]) { throw 'Checksum failed' }
Move-Item "$file.download" $file -Force -ErrorAction Stop
Start-Process $file
```

This preview is unsigned. Windows may display a publisher warning. Verify the source and the SHA-256 hash on the release page before running it. To open it again, run `Start-Process "$env:LOCALAPPDATA\Veylit\Veylit.exe"` if you installed it with PowerShell.

## Use the island

The compact island hides when the active window fills the primary screen. Hover at the top center to open the island. Click to keep it open. Press Esc or click away to collapse. Use the gear or right-click the tray icon to switch between **Notch**, **Liquid Glass**, and **Floating**, enable the idle clock, change hover behavior, or quit. These preferences are saved on this PC. The plain black notch is intentionally empty when idle. The tray icon may be under the hidden icons arrow.

| Shortcut | Action |
| --- | --- |
| Ctrl+Alt+Space | Toggle the island |
| Ctrl+Alt+N | Write a quick note |
| Ctrl+Alt+V | View text clipboard history |
| Ctrl+Alt+P | Toggle privacy mode |

- **Now Playing** follows the current Windows media session. A new song briefly shows the artwork, title and artist. Click or drag the timeline to seek. Artwork, timing and controls depend on the player. The volume slider controls the default output. Changes to volume and charging status briefly appear in the compact island. The battery or headphones button opens Devices with links to Windows sound and Bluetooth settings.
- **Today** shows the date and time and supports one local alarm. Enter a 24-hour time such as `15:30`. The alert requires Veylit to be running and the PC awake.
- **Focus** supports presets and custom timers, pause, resume, five-minute extensions and reset. Choose the lightbulb to keep the PC awake while the timer runs. Pausing or ending releases the request. Leave Veylit running during a session.
- **Shelf** holds up to 100 paths for the current session. Drop files or use Add files. Click an item to reveal it in Explorer or drag it out to copy. Clearing the shelf leaves your files alone.
- **Drop** opens Windows Share for files you select or drag onto the open Drop card. Choose a nearby PC or another available target in the Windows panel. You can also share files from the Shelf. Nearby sharing must be available and enabled on both PCs.
- **Note** saves a single plain-text note in `%LOCALAPPDATA%\Veylit\note.txt`. Avoid storing secrets there.
- **Clips** starts off. Enabling it captures up to 20 recent text copies in memory, which can include sensitive information. Type to filter the list and click an entry to copy again. Disable or quit to clear the list. Privacy mode hides content and pauses capture until you turn it off.

To uninstall, quit Veylit and delete the downloaded executable. The note and preferences remain in `%LOCALAPPDATA%\Veylit`. Delete them separately if you no longer need them.

## Scope and development

The Swift app and Mac build scripts are unchanged. This preview uses WPF, Windows media sessions and NAudio. Windows fonts, icons and translucent glass differ from macOS. Sharing uses the system panel. The Mac app's calendar sync, iPhone activities, Android Quick Share, direct Bluetooth controls, lock-screen integration, undo, desktop switching, automatic privacy detection and updater are absent. Install future previews manually. This Windows build sends no analytics.

Build with the .NET 10 SDK from the repository root. Choose `win-arm64` instead for Windows on Arm.

```powershell
dotnet publish windows -c Release -r win-x64 --self-contained -o dist
Start-Process .\dist\Veylit.exe
```

The Windows workflow builds and runs both architectures. To run the UI checks manually, launch the published executable with `--smoke-test` from an empty working directory. The checks write screenshots there and exit with a nonzero code on failure. Test a physical machine separately for media, battery, tray, shortcuts and Explorer drag-and-drop.

Veylit is MIT licensed. NAudio.Core and NAudio.Wasapi 2.2.1 are MIT licensed, © Mark Heath 2023. Runtime and dependency notices accompany the release.
