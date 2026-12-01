// The expanded cards. Each reads only the model it needs.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

private func clock(_ seconds: Double) -> String {
    let n = Int(max(0, seconds.isFinite ? seconds : 0))
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
}

/// A soft rounded "well" that groups related content inside a card.
struct Well<Content: View>: View {
    var padding: CGFloat = Space.m
    @ViewBuilder var content: () -> Content
    @State private var hover = false
    var body: some View {
        content()
            .padding(.horizontal, padding).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(hover ? 0.075 : 0.05)))
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// MARK: - Now Playing

struct MediaCard: View {
    var body: some View {
        let media = MediaModel.shared
        if !media.active {
            EmptyCard(symbol: "music.note", title: media.error ?? "Nothing playing",
                      detail: "Play something in Music, Spotify, Podcasts or your browser.",
                      actionTitle: media.error == nil ? nil : "Reconnect", action: { MediaEngine.shared.retry() })
        } else {
            VStack(spacing: 12) {
                // Artwork, then title and artist held together as one unit.
                HStack(alignment: .center, spacing: 14) {
                    Button { media.openApp() } label: {
                        ArtworkView(image: media.artwork, appIcon: media.appIcon, size: 60, radius: 13, glow: true)
                    }
                    .buttonStyle(HoverLiftStyle())
                    .help("Open \(media.appName)")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(media.displayTitle)
                            .font(.system(size: 15, weight: .semibold)).tracking(-0.2)
                            .lineLimit(1).truncationMode(.tail)
                        HStack(spacing: 5) {
                            Text(media.displayArtist).lineLimit(1).truncationMode(.tail)
                            if !media.album.isEmpty && media.album != media.title {
                                Text("·").foregroundStyle(Ink.quaternary)
                                Text(media.album).lineLimit(1).truncationMode(.tail).foregroundStyle(Ink.tertiary).layoutPriority(-1)
                            }
                        }
                        .font(.system(size: 12.5)).foregroundStyle(Ink.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Waveform(playing: media.playing, color: media.accent).frame(width: 20, height: 16)
                }
                ScrubberRow()
                ControlsRow()
            }
        }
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
            .scaleEffect(configuration.isPressed ? 0.95 : (hover ? 1.035 : 1))
            .shadow(color: .black.opacity(hover ? 0.35 : 0), radius: 8, y: 4)
            .animation(Motion.snappy, value: configuration.isPressed)
            .animation(Motion.snappy, value: hover)
            .onHover { hover = $0 }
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
            TransportRow()
        }
        .frame(height: 38)
    }
}

private struct TransportRow: View {
    var body: some View {
        let media = MediaModel.shared
        HStack(spacing: 10) {
            Button { media.supportsSkip15 ? media.scrub(to: max(0, media.elapsed() - 15)) : MediaEngine.shared.previous() } label: {
                Image(systemName: media.supportsSkip15 ? "gobackward.15" : "backward.fill").font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 32)).disabled(!media.canSkip)
            .accessibilityLabel(media.supportsSkip15 ? "Back 15 seconds" : "Previous")
            Button { MediaEngine.shared.toggle(); haptic() } label: {
                Image(systemName: media.playing ? "pause.fill" : "play.fill").font(.system(size: 20, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace.offUp))
            }
            .buttonStyle(IconButtonStyle(size: 38))
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(media.playing ? "Pause" : "Play")
            Button { media.supportsSkip15 ? media.scrub(to: min(media.duration, media.elapsed() + 15)) : MediaEngine.shared.next() } label: {
                Image(systemName: media.supportsSkip15 ? "goforward.15" : "forward.fill").font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 32)).disabled(!media.canSkip)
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
                Text(clock(elapsed)).frame(width: 38, alignment: .leading)
                CapsuleSlider(value: elapsed / max(1, media.duration), tint: .white, label: "Playback position",
                              onChange: { scrubbing = $0 * media.duration },
                              onCommit: { media.scrub(to: $0 * media.duration); scrubbing = nil })
                    .animation(scrubbing == nil ? .linear(duration: 0.5) : nil, value: elapsed)
                Text("−" + clock(media.duration - elapsed)).frame(width: 42, alignment: .trailing)
            }
            .font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundStyle(Ink.tertiary)
            .onAppear { Ticker.shared.acquire("island") }
            .onDisappear { Ticker.shared.release("island") }
        } else {
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 6, height: 6)
                Text("LIVE").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Ink.secondary)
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
                    .font(.system(size: 11.5, weight: .semibold))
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
                .background(Circle().fill(hover ? Ink.fillHover : Ink.fill))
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
        let live = LiveCenter.shared, cal = CalendarModel.shared
        var h: CGFloat = 0
        let activities = min(2, live.activities.count)
        h += CGFloat(activities) * 52
        h += cal.title != nil ? 68 : 46
        h += 46                                    // alarm row
        if !live.notices.isEmpty { h += 30 }       // latest alert line
        let rows = activities + 2 + (live.notices.isEmpty ? 0 : 1)
        return min(240, h + CGFloat(max(0, rows - 1)) * 6)
    }
}

struct TodayCard: View {
    var body: some View {
        let live = LiveCenter.shared
        VStack(spacing: 6) {
            ForEach(live.activities.prefix(2)) { a in
                Well { ActivityRow(activity: a) }.frame(height: 52)
            }
            MeetingRow()
            AlarmRow()
            if let latest = live.notices.first {
                HStack(spacing: 8) {
                    Image(systemName: latest.symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(latest.tint).frame(width: 16)
                    Text(latest.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(latest.detail).font(.system(size: 11.5)).foregroundStyle(Ink.tertiary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(latest.date, style: .time).font(.system(size: 10.5)).foregroundStyle(Ink.quaternary)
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
                            Text(live ? "NOW · \(countdown(start, cal.end, now: ctx.date)) left" : "UP NEXT · in \(countdown(start, cal.end, now: ctx.date))")
                                .font(.system(size: 9.5, weight: .bold)).tracking(0.5).foregroundStyle(cal.color)
                            Text(title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                            Text(range(start, cal.end)).font(.system(size: 11)).foregroundStyle(Ink.tertiary).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        if let join = cal.joinURL {
                            Button { NSWorkspace.shared.open(join) } label: { Label("Join", systemImage: "video.fill") }
                                .buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.focus))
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
                        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(cal.connected ? Ink.secondary : Ink.primary)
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
                    Text("Alarm").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.secondary)
                    Spacer()
                    DatePicker("Alarm time", selection: $time, displayedComponents: .hourAndMinute).labelsHidden().datePickerStyle(.field).controlSize(.small).fixedSize()
                    Button("Set") { live.setAlarm(LiveCenter.nextAlarm(time: time)); haptic() }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.alarm))
                }
            }
        }
        .frame(height: 46)
    }
}

// MARK: - Focus

struct FocusCard: View {
    @State private var custom = 30
    var body: some View {
        let a = Activities.shared
        if a.completed {
            HStack(spacing: Space.l) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 40)).foregroundStyle(Ink.focus)
                    .symbolEffect(.bounce, value: a.completed)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Session complete").font(.system(size: 16, weight: .semibold))
                    Text("Nice work. Take a short break.").font(.system(size: 12)).foregroundStyle(Ink.secondary)
                }
                Spacer()
                Button("Again") { a.start(minutes: max(1, Int(a.total / 60))) }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.focus))
                Button("Done") { withAnimation(Motion.smooth) { a.reset() } }.buttonStyle(ChipButtonStyle())
            }
            .frame(maxHeight: .infinity)
        } else if a.hasTimer {
            HStack(spacing: Space.xl) {
                ZStack {
                    ProgressRing(progress: a.progress, tint: a.paused > 0 ? Ink.secondary : Ink.focus, lineWidth: 6)
                    Text(a.timerText).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                }
                .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 4) {
                    Text(a.paused > 0 ? "Paused" : "Focusing").font(.system(size: 16, weight: .semibold))
                    Text(a.paused > 0 ? "\(Int(ceil(a.remaining / 60))) min left" : "Ends at \(a.endsAt.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12)).foregroundStyle(Ink.secondary)
                    Spacer(minLength: 6)
                    HStack(spacing: Space.s) {
                        Button { a.togglePause() } label: { Image(systemName: a.paused > 0 ? "play.fill" : "pause.fill").font(.system(size: 13, weight: .semibold)) }
                            .buttonStyle(IconButtonStyle(size: 32, filled: true)).accessibilityLabel(a.paused > 0 ? "Resume" : "Pause")
                        Button("+5 min") { a.extend() }.buttonStyle(ChipButtonStyle())
                        Button("End") { withAnimation(Motion.smooth) { a.reset() } }.buttonStyle(ChipButtonStyle())
                        Spacer()
                        Button { a.awake.toggle() } label: { Image(systemName: a.awake ? "cup.and.saucer.fill" : "cup.and.saucer").font(.system(size: 11.5)) }
                            .buttonStyle(IconButtonStyle(size: 30, filled: a.awake))
                            .foregroundStyle(a.awake ? Ink.focus : Ink.secondary)
                            .help(a.awake ? "Keeping your Mac awake" : "Keep Mac awake during the session")
                    }
                }
                .frame(height: 92)
            }
            .frame(maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.m) {
                    Image(systemName: "timer").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.focus)
                        .frame(width: 34, height: 34).background(Circle().fill(Ink.focus.opacity(0.15)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Start a focus session").font(.system(size: 14, weight: .semibold))
                        Text("The time stays in your menu bar.").font(.system(size: 11.5)).foregroundStyle(Ink.secondary)
                    }
                    Spacer()
                }
                HStack(spacing: 6) {
                    ForEach([15, 25, 50], id: \.self) { m in
                        Button("\(m) min") { withAnimation(Motion.smooth) { a.start(minutes: m) }; haptic() }.buttonStyle(ChipButtonStyle())
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 0) {
                        Button { custom = max(1, custom - 5) } label: { Image(systemName: "minus").font(.system(size: 10, weight: .bold)) }.buttonStyle(IconButtonStyle(size: 26))
                        Text("\(custom)").font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().frame(width: 30)
                            .contentTransition(.numericText())
                        Button { custom = min(180, custom + 5) } label: { Image(systemName: "plus").font(.system(size: 10, weight: .bold)) }.buttonStyle(IconButtonStyle(size: 26))
                    }
                    .background(Capsule().fill(Ink.fill))
                    .animation(Motion.snappy, value: custom)
                    Button("Start") { withAnimation(Motion.smooth) { a.start(minutes: custom) }; haptic() }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.focus))
                }
            }
            .frame(maxHeight: .infinity)
        }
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
                Text("Drop files on the island").font(.system(size: 13.5, weight: .semibold))
                Text("They stay where they are. The shelf keeps a shortcut for dragging, previewing or AirDrop.")
                    .font(.system(size: 11.5)).foregroundStyle(Ink.tertiary).multilineTextAlignment(.center).frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(IslandModel.shared.dropTargeted ? 0.5 : 0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(IslandModel.shared.dropTargeted ? 0.06 : 0.02)))
            .padding(.bottom, 2)
        } else {
            VStack(spacing: Space.s) {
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
                HStack(spacing: Space.s) {
                    Text(a.shelfMessage.isEmpty ? "\(a.files.count) item\(a.files.count == 1 ? "" : "s") · drag out to use" : a.shelfMessage)
                        .font(.system(size: 11)).foregroundStyle(a.shelfMessage.isEmpty ? Ink.tertiary : Ink.alarm)
                    Spacer()
                    Button { a.airDrop(a.files) } label: { Label("AirDrop", systemImage: "airplayaudio") }.buttonStyle(ChipButtonStyle())
                    Button("Clear") { withAnimation(Motion.morph) { a.files.removeAll() } }.buttonStyle(ChipButtonStyle())
                }
            }
        }
    }
}

private struct FileTile: View {
    let url: URL
    let hovered: Bool
    var body: some View {
        VStack(spacing: 5) {
            FileIcon(url: url, size: 42)
            Text(url.lastPathComponent).font(.system(size: 10, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                .foregroundStyle(Ink.secondary).frame(width: 68, height: 26, alignment: .top)
        }
        .padding(6)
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

// MARK: - Note

struct NoteCard: View {
    @FocusState private var focused: Bool
    var body: some View {
        let a = Activities.shared
        VStack(spacing: Space.s) {
            ZStack(alignment: .topLeading) {
                if a.note.isEmpty {
                    Text("A thought, a task, a little reminder…").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
                        .padding(.horizontal, 14).padding(.vertical, 11).allowsHitTesting(false)
                }
                TextEditor(text: Binding(get: { a.note }, set: { a.note = $0 }))
                    .focused($focused)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .accessibilityLabel("Quick note")
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(focused ? 0.07 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(focused ? 0.16 : 0), lineWidth: 1))
            .animation(.easeOut(duration: 0.15), value: focused)
            .onTapGesture { IslandController.shared?.panel.makeKey(); focused = true }
            .onAppear { if IslandController.shared?.panel.isKeyWindow == true { focused = true } }
            HStack(spacing: Space.s) {
                Toggle("Show first line in the island", isOn: Binding(get: { a.taskPinned }, set: { v in withAnimation(Motion.morph) { a.taskPinned = v } }))
                    .toggleStyle(.switch).controlSize(.mini).font(.system(size: 11)).foregroundStyle(Ink.secondary)
                    .disabled(a.task.isEmpty)
                Spacer()
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a.note, forType: .string); haptic() } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(IconButtonStyle(size: 24)).help("Copy note").disabled(a.note.isEmpty)
                Text("Saved").font(.system(size: 10.5)).foregroundStyle(Ink.quaternary)
            }
        }
    }
}
