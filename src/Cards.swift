// The expanded cards. Each reads only the model it needs.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

func playerClock(_ seconds: Double) -> String {
    let n = Int(max(0, seconds.isFinite ? seconds : 0))
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
}

/// The time either side of a playback bar. Its width follows the duration, so the bar doesn't resize as time passes.
struct PlayerTime: View {
    let seconds: Double, duration: Double
    var isRemaining = false

    var text: String { (isRemaining ? "−" : "") + playerClock(seconds) }
    var width: CGFloat { (isRemaining ? 42 : 38) + (duration >= 3600 ? 16 : 0) }
    var body: some View { Text(text).frame(width: width, alignment: isRemaining ? .trailing : .leading) }
}

/// A soft rounded "well" that groups related content inside a card.
struct Well<Content: View>: View {
    var padding: CGFloat = Space.m
    var vertical: CGFloat = 10
    @ViewBuilder var content: () -> Content
    @State private var hover = false
    var body: some View {
        content()
            .padding(.horizontal, padding).padding(.vertical, vertical)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hover ? Ink.fillHover.opacity(0.75) : Ink.well))
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// MARK: - Now Playing

struct MediaCard: View {
    var body: some View {
        let media = MediaModel.shared, compact = IslandModel.shared.compact
        if !media.active {
            EmptyCard(symbol: "music.note", title: media.error ?? "Nothing playing",
                      detail: "Play something in Music, Spotify, Podcasts or your browser.",
                      actionTitle: media.error == nil ? nil : "Reconnect", action: { MediaEngine.shared.retry() })
        } else {
            VStack(spacing: compact ? 7 : 12) {
                if let picked = Players.shared.featured { PickedPlayerCard(player: picked) } else {
                // Artwork, then title and artist held together as one unit.
                HStack(alignment: .center, spacing: 14) {
                    OpenPlayingButton(app: media.appName, title: media.displayTitle, action: media.openApp) {
                        ArtworkView(image: media.picture, appIcon: media.icon, size: compact ? 48 : 60, radius: compact ? 11 : 13, badge: !media.artworkIsIcon, glow: !media.artworkIsIcon)
                    } detail: {
                        HStack(spacing: 5) {
                            Text(media.displayArtist).lineLimit(1).truncationMode(.tail)
                            if !media.album.isEmpty && media.album != media.title {
                                Text("·").foregroundStyle(Ink.quaternary)
                                Text(media.album).lineLimit(1).truncationMode(.tail).foregroundStyle(Ink.tertiary).layoutPriority(-1)
                            }
                        }
                    }
                    PlaybackBars(width: 20, height: 16).opacity(media.playing ? 1 : 0.45)
                }
                ScrubberRow()
                ControlsRow()
                }
                if !Players.shared.others.isEmpty {
                    PlayerRows()
                } else if Players.shared.list.isEmpty, let other = SecondPlayer.shared.shown {
                    SecondPlayerRow(track: other).transition(.opacity.combined(with: .offset(y: 6)))
                }
            }
            .onAppear { Players.shared.enter() }
            .onDisappear { Players.shared.leave() }
        }
    }
}

/// The artwork and the names beside it, as one button that goes to what's playing.
struct OpenPlayingButton<Artwork: View, Detail: View>: View {
    let app: String, title: String, action: () -> Void
    @ViewBuilder let artwork: Artwork
    @ViewBuilder let detail: Detail
    @State private var hover = false
    @State private var pressed = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                artwork.modifier(HoverLift(hover: hover, pressed: pressed)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(title).font(.system(size: 15, weight: .semibold)).tracking(-0.2).lineLimit(1).truncationMode(.tail)
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.secondary)
                            .opacity(hover ? 1 : 0).accessibilityHidden(true)
                    }
                    detail.font(.system(size: 13)).foregroundStyle(Ink.secondary)
                }
            }
            .contentShape(Rectangle())
            .animation(Motion.snappy, value: hover)
            .onHover { hover = $0 }
        }
        .buttonStyle(PressReader(pressed: $pressed))
        .help("Open \(app)").accessibilityHint("Opens \(app)")
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
private struct PressReader: ButtonStyle {
    @Binding var pressed: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { pressed = $1 }
    }
}

/// Lifts slightly on hover and dips on press — for artwork and tiles.
struct HoverLiftStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HoverLiftBody(configuration: configuration) }
}
private struct HoverLiftBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hover = false
    var body: some View {
        configuration.label
            .modifier(HoverLift(hover: hover, pressed: configuration.isPressed))
            .onHover { hover = $0 }
    }
}
private struct HoverLift: ViewModifier {
    let hover: Bool, pressed: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed ? 0.95 : (hover ? 1.035 : 1))
            .shadow(color: .black.opacity(hover ? 0.35 : 0), radius: 8, y: 4)
            .animation(Motion.snappy, value: pressed)
            .animation(Motion.snappy, value: hover)
    }
}

/// Volume on the left, transport in the centre, output on the right — the
/// same arrangement as the Now Playing module in Control Center.
private struct ControlsRow: View {
    var body: some View {
        ZStack {
            HStack {
                VolumeControl()
                Spacer()
                OutputPicker()
            }
            if MediaModel.shared.isStandIn {
                let media = MediaModel.shared
                Button("Open \(media.appName)", action: media.openApp).buttonStyle(ChipButtonStyle())
                    .help("macOS only lets this be paused in \(media.appName)")
            } else { TransportRow() }
        }
        .frame(height: 38)
    }
}

private struct TransportRow: View {
    var body: some View {
        let media = MediaModel.shared
        HStack(spacing: 14) {
            Button { media.supportsSkip15 ? media.scrub(to: max(0, media.elapsed() - 15)) : MediaEngine.shared.previous() } label: {
                Image(systemName: media.supportsSkip15 ? "gobackward.15" : "backward.fill").font(.system(size: 16, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 34)).disabled(!media.canSkip)
            .accessibilityLabel(media.supportsSkip15 ? "Back 15 seconds" : "Previous")
            Button { MediaEngine.shared.toggle(); haptic() } label: {
                Image(systemName: media.playing ? "pause.fill" : "play.fill").font(.system(size: 23, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace.offUp))
            }
            .buttonStyle(IconButtonStyle(size: 38))
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(media.playing ? "Pause" : "Play")
            Button { media.supportsSkip15 ? media.scrub(to: min(media.duration, media.elapsed() + 15)) : MediaEngine.shared.next() } label: {
                Image(systemName: media.supportsSkip15 ? "goforward.15" : "forward.fill").font(.system(size: 16, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 34)).disabled(!media.canSkip)
            .accessibilityLabel(media.supportsSkip15 ? "Forward 15 seconds" : "Next")
        }
    }
}

private struct ScrubberRow: View {
    @State private var scrubbing: Double?
    var body: some View {
        let media = MediaModel.shared
        if media.duration > 0 {
            let elapsed = scrubbing ?? media.elapsed(at: Ticker.shared.now)
            HStack(spacing: 10) {
                PlayerTime(seconds: elapsed, duration: media.duration)
                CapsuleSlider(value: elapsed / max(1, media.duration), tint: .white, label: "Playback position",
                              onChange: { scrubbing = $0 * media.duration },
                              onCommit: { media.scrub(to: $0 * media.duration); scrubbing = nil })
                    .animation(scrubbing == nil ? .linear(duration: 0.5) : nil, value: elapsed)
                PlayerTime(seconds: media.duration - elapsed, duration: media.duration, isRemaining: true)
            }
            .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Ink.tertiary)
            .onAppear { Ticker.shared.acquire("island") }
            .onDisappear { Ticker.shared.release("island") }
        } else if media.isStandIn {
            Color.clear.frame(height: 14)
        } else {
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 6, height: 6)
                Text("LIVE").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.secondary)
                Spacer()
            }.frame(height: 14)
        }
    }
}

/// A speaker whose waves fill with the level, and a short slider beside it.
private struct VolumeControl: View {
    var body: some View {
        let system = SystemModel.shared
        let silent = system.muted || system.volume < 0.001
        HStack(spacing: 6) {
            Button { SystemMonitor.shared.toggleMute(); haptic() } label: {
                Image(systemName: silent ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: Double(system.volume))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(silent ? Ink.tertiary : Ink.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 18, alignment: .leading)
            }
            .buttonStyle(IconButtonStyle(size: 28))
            .disabled(!system.muteSupported && !system.volumeSupported)
            .accessibilityLabel(system.muted ? "Unmute" : "Mute")
            CapsuleSlider(value: silent ? 0 : Double(system.volume), tint: Color.white.opacity(0.9), label: "Volume",
                          onChange: { SystemMonitor.shared.setVolume(Float($0)) })
                .frame(width: 78)
                .disabled(!system.volumeSupported)
                .opacity(system.volumeSupported ? 1 : 0.4)
        }
        .help(system.volumeSupported ? "Volume \(Int(system.volume * 100))%" : (system.audioError ?? "This output has a fixed volume"))
    }
}

/// Where sound plays. A single glyph; the menu lists every output.
private struct OutputPicker: View {
    @State private var hover = false
    var body: some View {
        let system = SystemModel.shared
        let current = system.outputs.first { $0.id == system.deviceID }
        Menu {
            Section("Output") {
                ForEach(system.outputs) { out in
                    Button {
                        Audio.setDefaultOutput(out.id); haptic()
                    } label: {
                        if out.id == system.deviceID { Label(out.name, systemImage: "checkmark") } else { Text(out.name) }
                    }
                }
            }
        } label: {
            Image(systemName: current?.symbol ?? "airplayaudio")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hover ? Ink.primary : Ink.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(hover ? Ink.fillHover : .clear))
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: hover)
        .help("Playing on \(system.deviceName)")
        .accessibilityLabel("Output: \(system.deviceName)")
    }
}

// MARK: - Today (meetings, live activities, alarms, alerts)

enum TodayLayout {
    @MainActor static var height: CGFloat {
        guard IslandModel.shared.modules.contains(.today) else { return 46 }
        let live = LiveCenter.shared, cal = CalendarModel.shared
        var h: CGFloat = 0
        let activities = min(2, live.activities.count)
        h += CGFloat(activities) * 60
        h += cal.title != nil ? 68 : 46
        h += 46                                    // alarm row
        if !live.notices.isEmpty { h += 30 }       // latest alert line
        let rows = activities + 2 + (live.notices.isEmpty ? 0 : 1)
        return min(300, h + CGFloat(max(0, rows - 1)) * Space.s)
    }
}

struct TodayCard: View {
    var body: some View {
        if IslandModel.shared.modules.contains(.today) { everything } else { AlarmRow() }
    }

    private var everything: some View {
        let live = LiveCenter.shared
        return VStack(spacing: Space.s) {
            ForEach(live.activities.prefix(2)) { a in
                Well(vertical: 6) { ActivityRow(activity: a) }.frame(height: 60)
            }
            MeetingRow()
            AlarmRow()
            if let latest = live.notices.first {
                HStack(spacing: 8) {
                    Image(systemName: latest.symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(latest.tint).frame(width: 16)
                    Text(latest.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(latest.detail).font(.system(size: 12)).foregroundStyle(Ink.tertiary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(latest.date, style: .time).font(.system(size: 11)).foregroundStyle(Ink.quaternary)
                    Button { withAnimation(Motion.smooth) { live.notices.removeAll() } } label: { Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)) }
                        .buttonStyle(IconButtonStyle(size: 18)).help("Clear alerts")
                }
                .padding(.horizontal, 6).frame(height: 30)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct MeetingRow: View {
    var body: some View {
        let cal = CalendarModel.shared
        if let title = cal.title, let start = cal.start {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                let live = start <= ctx.date
                Well {
                    HStack(spacing: Space.m) {
                        RoundedRectangle(cornerRadius: 2).fill(cal.color).frame(width: 4, height: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(live ? "Now · \(countdown(start, cal.end, now: ctx.date)) left" : "Up next · in \(countdown(start, cal.end, now: ctx.date))")
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(cal.color)
                            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Text(range(start, cal.end)).font(.system(size: 11)).foregroundStyle(Ink.tertiary).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        if let join = cal.joinURL {
                            Button { NSWorkspace.shared.open(join) } label: { Label("Join", systemImage: "video.fill") }
                                .buttonStyle(start.timeIntervalSince(ctx.date) < 900 ? ChipButtonStyle(prominent: true, tint: Ink.focus) : ChipButtonStyle())
                        } else {
                            Button { if let url = URL(string: "ical://date/\(Int(start.timeIntervalSinceReferenceDate))") { NSWorkspace.shared.open(url) } } label: {
                                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
                            }
                            .buttonStyle(IconButtonStyle(size: 26, filled: true)).help("Open in Calendar")
                        }
                    }
                }
                .frame(height: 68)
            }
        } else {
            Well {
                HStack(spacing: Space.m) {
                    Image(systemName: cal.connected ? "calendar.badge.checkmark" : "calendar").font(.system(size: 14, weight: .medium)).foregroundStyle(Ink.secondary).frame(width: 22)
                    Text(cal.connected ? "No more meetings this week" : (cal.denied ? "Calendar access is off" : "See your next meeting here"))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(cal.connected ? Ink.secondary : Ink.primary)
                    Spacer()
                    if !cal.connected {
                        Button(cal.denied ? "Settings" : "Connect") {
                            if cal.denied, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
                            else { CalendarEngine.shared.connect() }
                        }.buttonStyle(ChipButtonStyle())
                    }
                }
            }
            .frame(height: 46)
        }
    }

    private func range(_ start: Date, _ end: Date?) -> String {
        let s = start.formatted(date: Calendar.current.isDateInToday(start) ? .omitted : .abbreviated, time: .shortened)
        guard let end else { return s }
        return s + " – " + end.formatted(date: .omitted, time: .shortened)
    }

    private func countdown(_ start: Date, _ end: Date?, now: Date) -> String {
        let target = start > now ? start : (end ?? start)
        let minutes = max(0, Int(ceil(target.timeIntervalSince(now) / 60)))
        if minutes >= 1440 { return "\(minutes / 1440)d" }
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes)m"
    }
}

private struct AlarmRow: View {
    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    var body: some View {
        let live = LiveCenter.shared
        Well {
            HStack(spacing: Space.m) {
                Image(systemName: live.alarmRinging ? "alarm.waves.left.and.right.fill" : "alarm.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.alarm).frame(width: 22)
                    .symbolEffect(.pulse, options: .repeating, isActive: live.alarmRinging)
                if live.alarmRinging {
                    Text("Time's up").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Snooze") { live.snooze() }.buttonStyle(ChipButtonStyle())
                    Button("Stop") { live.stopAlarm() }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.alarm))
                } else if let date = live.alarmDate {
                    Text(date.formatted(date: .omitted, time: .shortened)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    Text(date, style: .relative).font(.system(size: 11)).foregroundStyle(Ink.tertiary)
                    Spacer()
                    Button("Cancel") { live.stopAlarm() }.buttonStyle(ChipButtonStyle())
                } else {
                    Text("Alarm").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    DatePicker("Alarm time", selection: $time, displayedComponents: .hourAndMinute).labelsHidden().datePickerStyle(.field).controlSize(.small).fixedSize()
                    Button("Set") { live.setAlarm(LiveCenter.nextAlarm(time: time)); haptic() }.buttonStyle(ChipButtonStyle(tinted: Ink.alarm))
                }
            }
        }
        .frame(height: 46)
    }
}

// MARK: - Shelf

struct ShelfCard: View {
    @State private var hovered: URL?
    var body: some View {
        let a = Activities.shared
        if a.files.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 22)).foregroundStyle(Ink.secondary)
                    .symbolEffect(.bounce, value: IslandModel.shared.dropTargeted)
                Text("Drop files on the island").font(.system(size: 14, weight: .semibold))
                Text(a.shelfMessage.isEmpty ? "Keep them close while you work. The originals stay put." : a.shelfMessage)
                    .font(.system(size: 12)).foregroundStyle(a.shelfMessage.isEmpty ? Ink.secondary : Ink.alarm)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { DropOutline(radius: 16) }
            .padding(.bottom, 2)
        } else {
            VStack(spacing: Space.s) {
                HStack(spacing: Space.s) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Space.s) {
                            ForEach(a.files, id: \.self) { url in
                                FileTile(url: url, hovered: hovered == url)
                                    .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
                                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    if a.files.count < Activities.shelfLimit { DropMoreTile() }
                }
                HStack(spacing: Space.s) {
                    Text(a.shelfMessage.isEmpty ? "\(a.files.count) item\(a.files.count == 1 ? "" : "s") · drag one out to use it" : a.shelfMessage)
                        .font(.system(size: 11)).foregroundStyle(a.shelfMessage.isEmpty ? Ink.tertiary : Ink.alarm)
                    Spacer()
                    Button { a.airDrop(a.files) } label: { Label("AirDrop", systemImage: "airplayaudio") }.buttonStyle(ChipButtonStyle())
                    Button("Clear") { a.clearShelf() }.buttonStyle(ChipButtonStyle())
                }
            }
        }
    }
}

/// Where files can be dropped. It lights up while one is held over the island.
private struct DropOutline: View {
    let radius: CGFloat
    var body: some View {
        let over = IslandModel.shared.dropTargeted, shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Color.white.opacity(over ? 0.06 : 0.02))
            .overlay(shape.strokeBorder(Color.white.opacity(over ? 0.5 : 0.18), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }
}

private struct DropMoreTile: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 17)).symbolEffect(.bounce, value: IslandModel.shared.dropTargeted)
            Text("Drop more").font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(IslandModel.shared.dropTargeted ? Ink.primary : Ink.secondary)
        .frame(width: FileTile.size.width, height: FileTile.size.height)
        .background { DropOutline(radius: 14) }
        .accessibilityElement(children: .combine)
    }
}

private struct FileTile: View {
    static let size = CGSize(width: 80, height: 85)
    let url: URL
    let hovered: Bool
    var body: some View {
        VStack(spacing: 5) {
            FileIcon(url: url, size: 42)
            Text(url.lastPathComponent).font(.system(size: 10, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                .foregroundStyle(Ink.secondary).frame(width: 68, height: 26, alignment: .top)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(hovered ? Ink.fillHover : Ink.fill))
        .overlay(alignment: .topTrailing) {
            if hovered {
                Button { Activities.shared.remove(url) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 18, filled: true)).offset(x: 4, y: -4)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .scaleEffect(hovered ? 1.04 : 1)
        .animation(Motion.snappy, value: hovered)
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onTapGesture { Activities.shared.preview(url) }
        .onDrag { NSItemProvider(object: url as NSURL) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Quick Look") { Activities.shared.preview(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("AirDrop") { Activities.shared.airDrop([url]) }
            Divider()
            Button("Remove from Shelf") { Activities.shared.remove(url) }
        }
        .help(url.lastPathComponent)
    }
}
