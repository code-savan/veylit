// The expanded cards. Each reads only the model it needs.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

private func clock(_ seconds: Double) -> String {
    let n = Int(max(0, seconds.isFinite ? seconds : 0))
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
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
            VStack(spacing: 9) {
                HStack(alignment: .center, spacing: 14) {
                    Button { media.openApp() } label: {
                        ArtworkView(image: media.artwork, appIcon: media.appIcon, size: 66, radius: 14)
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("Open \(media.appName)")
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(media.displayTitle).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 6)
                            Waveform(playing: media.playing, color: media.accent).frame(width: 18, height: 14)
                        }
                        Text(media.displayArtist).font(.system(size: 12.5)).foregroundStyle(Ink.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        TransportRow()
                    }
                    .frame(height: 66)
                }
                ScrubberRow()
                VolumeRow()
            }
            .contentTransition(.opacity)
        }
    }
}

private struct TransportRow: View {
    var body: some View {
        let media = MediaModel.shared
        HStack(spacing: 6) {
            Button { media.supportsSkip15 ? media.scrub(to: max(0, media.elapsed() - 15)) : MediaEngine.shared.previous() } label: {
                Image(systemName: media.supportsSkip15 ? "gobackward.15" : "backward.fill").font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 30)).disabled(!media.canSkip)
            .accessibilityLabel(media.supportsSkip15 ? "Back 15 seconds" : "Previous")
            Button { MediaEngine.shared.toggle(); haptic() } label: {
                Image(systemName: media.playing ? "pause.fill" : "play.fill").font(.system(size: 19, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace.offUp))
            }
            .buttonStyle(IconButtonStyle(size: 34))
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(media.playing ? "Pause" : "Play")
            Button { media.supportsSkip15 ? media.scrub(to: min(media.duration, media.elapsed() + 15)) : MediaEngine.shared.next() } label: {
                Image(systemName: media.supportsSkip15 ? "goforward.15" : "forward.fill").font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 30)).disabled(!media.canSkip)
            .accessibilityLabel(media.supportsSkip15 ? "Forward 15 seconds" : "Next")
            Spacer(minLength: 0)
        }
        .padding(.leading, -6)
    }
}

private struct ScrubberRow: View {
    @State private var scrubbing: Double?
    var body: some View {
        let media = MediaModel.shared
        if media.duration > 0 {
            TimelineView(.animation(minimumInterval: 0.5, paused: !media.playing || scrubbing != nil)) { ctx in
                let elapsed = scrubbing ?? media.elapsed(at: ctx.date)
                HStack(spacing: 9) {
                    Text(clock(elapsed)).frame(width: 38, alignment: .leading)
                    CapsuleSlider(value: elapsed / max(1, media.duration), tint: .white, label: "Playback position",
                                  onChange: { scrubbing = $0 * media.duration },
                                  onCommit: { media.scrub(to: $0 * media.duration); scrubbing = nil })
                    Text("−" + clock(media.duration - elapsed)).frame(width: 42, alignment: .trailing)
                }
                .font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundStyle(Ink.tertiary)
            }
        } else {
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 6, height: 6)
                Text("LIVE").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Ink.secondary)
                Spacer()
            }.frame(height: 14)
        }
    }
}

private struct VolumeRow: View {
    var body: some View {
        let system = SystemModel.shared
        HStack(spacing: 9) {
            Button { SystemMonitor.shared.toggleMute() } label: {
                Image(systemName: system.muted || system.volume < 0.001 ? "speaker.slash.fill" : "speaker.wave.1.fill")
                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Ink.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(IconButtonStyle(size: 22))
            .disabled(!system.muteSupported && !system.volumeSupported)
            .accessibilityLabel(system.muted ? "Unmute" : "Mute")
            CapsuleSlider(value: Double(system.volume), tint: Color.white.opacity(0.85), label: "Output volume",
                          onChange: { SystemMonitor.shared.setVolume(Float($0)) })
                .disabled(!system.volumeSupported)
                .opacity(system.volumeSupported ? 1 : 0.4)
            HStack(spacing: 4) {
                Image(systemName: outputSymbol(system.deviceName)).font(.system(size: 10, weight: .semibold))
                Text(system.deviceName).lineLimit(1)
            }
            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Ink.tertiary)
            .frame(maxWidth: 130, alignment: .trailing)
            .help(system.audioError ?? "Output: \(system.deviceName)")
        }
        .padding(.leading, -5)
    }
    private func outputSymbol(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        if n.contains("headphone") || n.contains("beats") { return "headphones" }
        if n.contains("display") || n.contains("hdmi") || n.contains("tv") { return "tv" }
        if n.contains("airplay") || n.contains("homepod") { return "homepod.fill" }
        return "hifispeaker.fill"
    }
}

// MARK: - Focus

struct FocusCard: View {
    @State private var custom = 30
    var body: some View {
        let a = Activities.shared
        if a.completed {
            HStack(spacing: 16) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 40)).foregroundStyle(Ink.focus)
                    .symbolEffect(.bounce, value: a.completed)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Session complete").font(.system(size: 16, weight: .semibold))
                    Text("Nice work. Take a short break.").font(.system(size: 12)).foregroundStyle(Ink.secondary)
                }
                Spacer()
                VStack(spacing: 6) {
                    Button("Again") { a.start(minutes: max(1, Int(a.total / 60))) }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.focus))
                    Button("Done") { withAnimation(Motion.smooth) { a.reset() } }.buttonStyle(ChipButtonStyle())
                }
            }
            .frame(maxHeight: .infinity)
        } else if a.hasTimer {
            HStack(spacing: 18) {
                ZStack {
                    ProgressRing(progress: a.progress, tint: a.paused > 0 ? Ink.secondary : Ink.focus, lineWidth: 6)
                    Text(a.timerText).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                }
                .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 4) {
                    Text(a.paused > 0 ? "Paused" : "Focusing").font(.system(size: 16, weight: .semibold))
                    Text(a.paused > 0 ? "\(Int(ceil(a.remaining / 60))) min left" : "Ends at \(a.endsAt.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12)).foregroundStyle(Ink.secondary)
                    Spacer(minLength: 6)
                    HStack(spacing: 6) {
                        Button { a.togglePause() } label: { Image(systemName: a.paused > 0 ? "play.fill" : "pause.fill").font(.system(size: 13, weight: .semibold)) }
                            .buttonStyle(IconButtonStyle(size: 32, filled: true)).accessibilityLabel(a.paused > 0 ? "Resume" : "Pause")
                        Button("+5 min") { a.extend() }.buttonStyle(ChipButtonStyle())
                        Button("End") { withAnimation(Motion.smooth) { a.reset() } }.buttonStyle(ChipButtonStyle())
                        Spacer()
                        Toggle(isOn: Binding(get: { a.awake }, set: { a.awake = $0 })) {
                            Image(systemName: "cup.and.saucer.fill").font(.system(size: 11))
                        }
                        .toggleStyle(.button).buttonStyle(IconButtonStyle(size: 28, filled: a.awake))
                        .foregroundStyle(a.awake ? Ink.focus : Ink.secondary)
                        .help(a.awake ? "Keeping your Mac awake" : "Keep Mac awake during the session")
                    }
                }
                .frame(height: 92)
            }
            .frame(maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start a focus session").font(.system(size: 15, weight: .semibold))
                        Text("Veylit keeps the time in your menu bar.").font(.system(size: 12)).foregroundStyle(Ink.secondary)
                    }
                    Spacer()
                    Image(systemName: "timer").font(.system(size: 22, weight: .medium)).foregroundStyle(Ink.focus)
                }
                HStack(spacing: 7) {
                    ForEach([15, 25, 50], id: \.self) { m in
                        Button("\(m) min") { withAnimation(Motion.smooth) { a.start(minutes: m) }; haptic() }.buttonStyle(ChipButtonStyle())
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 0) {
                        Button { custom = max(1, custom - 5) } label: { Image(systemName: "minus").font(.system(size: 10, weight: .bold)) }.buttonStyle(IconButtonStyle(size: 24))
                        Text("\(custom)").font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().frame(width: 30)
                            .contentTransition(.numericText())
                        Button { custom = min(180, custom + 5) } label: { Image(systemName: "plus").font(.system(size: 10, weight: .bold)) }.buttonStyle(IconButtonStyle(size: 24))
                    }
                    .padding(.horizontal, 2).background(Capsule().fill(Ink.fill))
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
                Text("Drop files on the island").font(.system(size: 13.5, weight: .semibold))
                Text("They stay where they are — the shelf keeps a shortcut for dragging, previewing or AirDrop.")
                    .font(.system(size: 11.5)).foregroundStyle(Ink.tertiary).multilineTextAlignment(.center).frame(maxWidth: 300)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(IslandModel.shared.dropTargeted ? 0.5 : 0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .padding(.vertical, 4)
        } else {
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(a.files, id: \.self) { url in
                            FileTile(url: url, hovered: hovered == url)
                                .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                    .padding(.vertical, 2)
                }
                HStack(spacing: 8) {
                    Text(a.shelfMessage.isEmpty ? "\(a.files.count) item\(a.files.count == 1 ? "" : "s") · drag out to use" : a.shelfMessage)
                        .font(.system(size: 11)).foregroundStyle(a.shelfMessage.isEmpty ? Ink.tertiary : Ink.alarm)
                    Spacer()
                    Button { a.airDrop(a.files) } label: { Label("AirDrop", systemImage: "airplayaudio").labelStyle(.titleOnly) }
                        .buttonStyle(ChipButtonStyle())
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
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovered ? Ink.fillHover : Ink.fill))
        .overlay(alignment: .topTrailing) {
            if hovered {
                Button { Activities.shared.remove(url) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 18, filled: true)).offset(x: 4, y: -4)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .scaleEffect(hovered ? 1.03 : 1)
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
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                if a.note.isEmpty {
                    Text("A thought, a task, a little reminder…").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
                        .padding(.horizontal, 13).padding(.vertical, 10).allowsHitTesting(false)
                }
                TextEditor(text: Binding(get: { a.note }, set: { a.note = $0 }))
                    .focused($focused)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .accessibilityLabel("Quick note")
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.fill))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(focused ? 0.18 : 0), lineWidth: 1))
            .onTapGesture { IslandController.shared?.panel.makeKey(); focused = true }
            .onAppear { if IslandController.shared?.panel.isKeyWindow == true { focused = true } }
            HStack(spacing: 8) {
                Toggle("Show first line in the island", isOn: Binding(get: { a.taskPinned }, set: { v in withAnimation(Motion.morph) { a.taskPinned = v } }))
                    .toggleStyle(.switch).controlSize(.mini).font(.system(size: 11)).foregroundStyle(Ink.secondary)
                    .disabled(a.task.isEmpty)
                Spacer()
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a.note, forType: .string); haptic() } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(IconButtonStyle(size: 22)).help("Copy note").disabled(a.note.isEmpty)
                Text("Saved").font(.system(size: 10.5)).foregroundStyle(Ink.quaternary)
            }
        }
    }
}

// MARK: - Up Next

struct CalendarCard: View {
    var body: some View {
        let cal = CalendarModel.shared
        if let title = cal.title, let start = cal.start {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                let live = start <= ctx.date
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 2).fill(cal.color).frame(width: 4).frame(maxHeight: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(live ? "NOW" : "UP NEXT").font(.system(size: 10, weight: .bold)).tracking(0.6).foregroundStyle(cal.color)
                            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                            Text(rangeText(start, cal.end) + (cal.location.map { $0.isEmpty ? "" : " · " + $0 } ?? ""))
                                .font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(countdown(start, cal.end, now: ctx.date)).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                            Text(live ? "left" : "to go").font(.system(size: 10.5)).foregroundStyle(Ink.tertiary)
                        }
                    }
                    if live, let end = cal.end, end > start {
                        ProgressView(value: min(1, max(0, ctx.date.timeIntervalSince(start) / end.timeIntervalSince(start)))).tint(cal.color).controlSize(.small)
                    }
                    HStack(spacing: 7) {
                        if let join = cal.joinURL {
                            Button { NSWorkspace.shared.open(join) } label: { Label("Join call", systemImage: "video.fill") }
                                .buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.focus))
                        }
                        Button("Open in Calendar") {
                            if let url = URL(string: "ical://date/\(Int(start.timeIntervalSinceReferenceDate))") { NSWorkspace.shared.open(url) }
                        }.buttonStyle(ChipButtonStyle())
                        Spacer()
                    }
                }
                .frame(maxHeight: .infinity)
            }
        } else if !cal.connected {
            EmptyCard(symbol: "calendar", title: cal.denied ? "Calendar access is off" : "See what's next",
                      detail: cal.denied ? "Allow Veylit under Privacy & Security → Calendars." : "Connect your calendars to see your next meeting and join it in one click.",
                      actionTitle: cal.denied ? "Open Settings" : "Connect",
                      action: {
                          if cal.denied, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
                          else { CalendarEngine.shared.connect() }
                      })
        } else {
            EmptyCard(symbol: "calendar.badge.checkmark", title: "A clear runway", detail: cal.status)
        }
    }

    private func rangeText(_ start: Date, _ end: Date?) -> String {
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

// MARK: - Alerts

struct AlertsCard: View {
    @State private var time = Date().addingTimeInterval(3600)
    var body: some View {
        let live = LiveCenter.shared
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: live.alarmRinging ? "alarm.waves.left.and.right.fill" : "alarm.fill")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.alarm)
                    .frame(width: 32, height: 32).background(Circle().fill(Ink.alarm.opacity(0.16)))
                    .symbolEffect(.pulse, options: .repeating, isActive: live.alarmRinging)
                if live.alarmRinging {
                    Text("Time's up").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button("Snooze 5 min") { live.snooze() }.buttonStyle(ChipButtonStyle())
                    Button("Stop") { live.stopAlarm() }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.alarm))
                } else if let date = live.alarmDate {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(date.formatted(date: .omitted, time: .shortened)).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                        Text(date, style: .relative).font(.system(size: 11)).foregroundStyle(Ink.tertiary)
                    }
                    Spacer()
                    Button("Cancel") { live.stopAlarm() }.buttonStyle(ChipButtonStyle())
                } else {
                    DatePicker("Alarm", selection: $time, displayedComponents: .hourAndMinute).labelsHidden().datePickerStyle(.field).controlSize(.small)
                    Spacer()
                    Button("Set alarm") { live.setAlarm(LiveCenter.nextAlarm(time: time)); haptic() }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.alarm))
                }
            }
            Rectangle().fill(Ink.hairline).frame(height: 1)
            if live.notices.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "bell.slash").foregroundStyle(Ink.tertiary)
                    Text("Quiet for now. Timers, meetings and alerts show up here.").font(.system(size: 12)).foregroundStyle(Ink.tertiary)
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(live.notices.prefix(6)) { item in
                            HStack(spacing: 9) {
                                Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(item.tint).frame(width: 18)
                                Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text(item.detail).font(.system(size: 11.5)).foregroundStyle(Ink.tertiary).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(item.date, style: .time).font(.system(size: 10.5)).foregroundStyle(Ink.quaternary)
                            }
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Button("Clear") { withAnimation(Motion.smooth) { live.notices.removeAll() } }.buttonStyle(ChipButtonStyle()).opacity(0.9)
                }
            }
        }
    }
}
