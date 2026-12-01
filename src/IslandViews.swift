// The island itself: one black surface that morphs between three states.
//
//   compact  — sits in the menu bar. Live activities sit in two "wings"
//              either side of the (real or virtual) notch.
//   peek     — grows a little to say something (new song, a notice), then
//              settles back without being asked.
//   expanded — the full card, with tabs for each activity.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct IslandRoot: View {
    var body: some View {
        IslandView()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
    }
}

struct IslandView: View {
    @State private var targeted = false

    var body: some View {
        let model = IslandModel.shared
        let mode = model.displayMode
        let size = model.targetSize
        let shape = IslandShape(flare: IslandModel.flare, radius: model.cornerRadius)
        let anim = Motion.pick(mode == .expanded ? Motion.grow : (mode == .peek ? Motion.grow : Motion.shrink))

        ZStack(alignment: .top) {
            switch mode {
            case .compact: CompactContent().transition(.materialize)
            case .peek: PeekContent().transition(.materialize)
            case .expanded: ExpandedContent().transition(.materialize)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(shape.fill(Color.black))
        .clipShape(shape)
        .overlay(shape.stroke(Color.white.opacity(targeted ? 0.5 : 0.07), lineWidth: targeted ? 1.5 : 0.5).opacity(mode == .compact && !targeted ? 0 : 1))
        .shadow(color: .black.opacity(mode == .compact ? 0 : 0.45), radius: mode == .compact ? 0 : 24, y: mode == .compact ? 0 : 10)
        .scaleEffect(model.hovering && mode == .compact && !Motion.reduceMotion ? 1.06 : 1, anchor: .top)
        .offset(x: model.nudge)
        .contentShape(shape)
        .onTapGesture { if mode != .expanded { IslandController.shared?.expand(pinned: true) } }
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            model.tab = .shelf
            let ok = Activities.shared.accept(providers)
            IslandController.shared?.open(.shelf, pinned: false)
            return ok
        }
        .onChange(of: targeted) { _, value in
            model.dropTargeted = value
            if value { IslandController.shared?.open(.shelf, pinned: false) }
        }
        .animation(anim, value: size)
        .animation(anim, value: mode)
        .animation(Motion.pick(Motion.snappy), value: model.hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Veylit island")
    }
}

// MARK: - Compact

struct CompactContent: View {
    var body: some View {
        let model = IslandModel.shared
        let kind = model.compactKind
        let wing = model.wing(for: kind)
        HStack(spacing: 0) {
            HStack(spacing: 0) { leading(kind); Spacer(minLength: 0) }
                .padding(.leading, 9).frame(width: wing)
            center(kind).frame(width: model.geometry.baseWidth)
            HStack(spacing: 0) { Spacer(minLength: 0); trailing(kind) }
                .padding(.trailing, 9).frame(width: wing)
        }
        .padding(.horizontal, IslandModel.flare)
        .frame(height: model.geometry.barHeight)
        .foregroundStyle(Ink.primary)
        .clipped()
        .animation(Motion.pick(Motion.morph), value: kind)
    }

    @ViewBuilder private func leading(_ kind: CompactKind) -> some View {
        let media = MediaModel.shared
        switch kind {
        case .media:
            AppIconView(icon: media.appIcon, fallback: media.artwork, size: 17)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        case .hud:
            Image(systemName: hudSymbol).font(.system(size: 12, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 20)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        case .timer:
            ProgressRing(progress: Activities.shared.progress, tint: Ink.focus, lineWidth: 2.4).frame(width: 14, height: 14)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        case .alarm:
            Image(systemName: "alarm.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.alarm)
                .symbolEffect(.pulse, options: .repeating)
        case .task:
            Image(systemName: "circle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.focus)
        case .shelf:
            Image(systemName: "tray.full.fill").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.secondary)
        case .idle, .privacy:
            EmptyView()
        }
    }

    @ViewBuilder private func trailing(_ kind: CompactKind) -> some View {
        let model = IslandModel.shared
        switch kind {
        case .media:
            Waveform(playing: MediaModel.shared.playing, color: MediaModel.shared.accent).frame(width: 16, height: 12)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        case .hud:
            if model.hud == .battery {
                Text("\(Int(model.hudValue * 100))%").font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(model.hudCharging ? Ink.focus : Ink.primary)
            } else {
                HUDBar(value: model.hudValue).frame(width: 36, height: 4)
            }
        case .timer:
            Text(Activities.shared.completed ? "Done" : Activities.shared.timerText)
                .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(Activities.shared.paused > 0 ? Ink.secondary : Ink.focus)
                .contentTransition(.numericText(countsDown: true))
        case .alarm:
            Waveform(playing: true, color: Ink.alarm, bars: 3).frame(width: 14, height: 12)
        case .task:
            if model.geometry.hasNotch {
                Text(Activities.shared.task).font(.system(size: 11.5, weight: .medium)).lineLimit(1).foregroundStyle(Ink.secondary)
            } else {
                Button { withAnimation(Motion.smooth) { Activities.shared.taskPinned = false } } label: {
                    Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold))
                }.buttonStyle(IconButtonStyle(size: 18)).help("Done")
            }
        case .shelf:
            Text("\(Activities.shared.files.count)").font(.system(size: 11.5, weight: .semibold)).monospacedDigit().foregroundStyle(Ink.secondary)
        case .idle, .privacy:
            EmptyView()
        }
    }

    @ViewBuilder private func center(_ kind: CompactKind) -> some View {
        let model = IslandModel.shared
        if model.geometry.hasNotch {
            Color.clear
        } else {
            switch kind {
            case .privacy:
                Image(systemName: "eye.slash.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.tertiary)
            case .task:
                Text(Activities.shared.task).font(.system(size: 11.5, weight: .medium)).lineLimit(1).foregroundStyle(Ink.primary).padding(.horizontal, 4)
            case .idle where P.idleClock:
                TimelineView(.everyMinute) { ctx in
                    Text(ctx.date, format: .dateTime.hour().minute()).font(.system(size: 11.5, weight: .semibold)).monospacedDigit().foregroundStyle(Ink.secondary)
                }
            default:
                Color.clear
            }
        }
    }

    private var hudSymbol: String {
        let model = IslandModel.shared
        switch model.hud {
        case .volume:
            if SystemModel.shared.muted || model.hudValue < 0.001 { return "speaker.slash.fill" }
            return model.hudValue < 0.34 ? "speaker.wave.1.fill" : (model.hudValue < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
        case .brightness: return model.hudValue < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .battery: return model.hudCharging ? "bolt.fill" : SystemModel.shared.batterySymbol
        case .none: return "circle"
        }
    }
}

struct HUDBar: View {
    var value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2))
                Capsule().fill(Color.white).frame(width: max(4, geo.size.width * max(0, min(1, value))))
            }
        }
        .animation(.interactiveSpring(response: 0.18, dampingFraction: 0.86), value: value)
        .accessibilityLabel("Level \(Int(value * 100)) percent")
    }
}

// MARK: - Peek

struct PeekContent: View {
    var body: some View {
        let model = IslandModel.shared
        VStack(spacing: 0) {
            Color.clear.frame(height: model.geometry.barHeight)
            Group {
                if let notice = LiveCenter.shared.visible { NoticeRow(notice: notice) }
                else if model.peek == .shelf { ShelfPeekRow() }
                else { TrackPeekRow() }
            }
            .padding(.horizontal, 18 + IslandModel.flare)
            .frame(height: 54)
        }
        .foregroundStyle(Ink.primary)
    }
}

private struct TrackPeekRow: View {
    var body: some View {
        let media = MediaModel.shared
        HStack(spacing: 11) {
            ArtworkView(image: media.artwork, appIcon: media.appIcon, size: 34, radius: 8, badge: false)
            VStack(alignment: .leading, spacing: 1) {
                Text(media.displayTitle).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(media.displayArtist).font(.system(size: 11.5)).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Waveform(playing: media.playing, color: media.accent).frame(width: 20, height: 16)
        }
    }
}

private struct NoticeRow: View {
    let notice: LiveNotice
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: notice.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(notice.tint)
                .frame(width: 32, height: 32).background(Circle().fill(notice.tint.opacity(0.18)))
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(notice.detail).font(.system(size: 11.5)).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if notice.kind == "alarm" {
                Button("Stop") { LiveCenter.shared.stopAlarm() }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.alarm))
            }
        }
    }
}

private struct ShelfPeekRow: View {
    var body: some View {
        let files = Activities.shared.files
        HStack(spacing: 11) {
            if let last = files.last { FileIcon(url: last, size: 30) }
            VStack(alignment: .leading, spacing: 1) {
                Text("Added to Shelf").font(.system(size: 13, weight: .semibold))
                Text(files.last?.lastPathComponent ?? "").font(.system(size: 11.5)).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer()
        }
    }
}

// MARK: - Expanded

struct ExpandedContent: View {
    var body: some View {
        let model = IslandModel.shared
        let g = model.geometry
        VStack(spacing: 0) {
            if model.headerInBar {
                IslandHeader().frame(height: max(g.barHeight, 34))
            } else {
                Color.clear.frame(height: g.barHeight)
                IslandHeader().frame(height: 34)
            }
            ZStack {
                card(model.tab)
                    .id(model.tab)
                    .transition(.asymmetric(
                        insertion: .move(edge: model.tabForward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: model.tabForward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(height: model.expandedContentHeight)
            .padding(.top, 4)
            .clipped()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16 + IslandModel.flare)
        .padding(.bottom, 2)
        .foregroundStyle(Ink.primary)
    }

    @ViewBuilder private func card(_ tab: IslandTab) -> some View {
        if Activities.shared.privacy && [.note, .calendar, .alerts].contains(tab) {
            PrivateCard()
        } else {
            switch tab {
            case .media: MediaCard()
            case .focus: FocusCard()
            case .shelf: ShelfCard()
            case .note: NoteCard()
            case .calendar: CalendarCard()
            case .alerts: AlertsCard()
            }
        }
    }
}

struct IslandHeader: View {
    @Namespace private var ns
    var body: some View {
        let model = IslandModel.shared
        let system = SystemModel.shared
        HStack(spacing: 2) {
            ForEach(IslandTab.allCases) { tab in
                TabButton(tab: tab, selected: model.tab == tab, namespace: ns)
            }
            Spacer(minLength: 8)
            if system.hasBattery {
                HStack(spacing: 4) {
                    Text("\(system.batteryLevel)%").font(.system(size: 11, weight: .medium)).monospacedDigit()
                    Image(systemName: system.batterySymbol).font(.system(size: 13)).symbolRenderingMode(.hierarchical)
                        .foregroundStyle(system.batteryLevel <= 20 && !system.plugged ? Color.red : (system.plugged ? Ink.focus : Ink.primary))
                }
                .foregroundStyle(Ink.secondary)
                .padding(.trailing, 4)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Battery \(system.batteryLevel) percent")
            }
            Button { withAnimation(Motion.snappy) { model.pinned.toggle() } } label: {
                Image(systemName: model.pinned ? "pin.fill" : "pin").font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(model.pinned ? 0 : 40))
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .help(model.pinned ? "Unpin" : "Keep open")
            Button { AppDelegate.shared?.openSettings() } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 11.5))
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .help("Veylit Settings")
        }
    }
}

private struct TabButton: View {
    let tab: IslandTab
    let selected: Bool
    let namespace: Namespace.ID
    @State private var hover = false
    var body: some View {
        Button { IslandModel.shared.select(tab) } label: {
            Image(systemName: tab.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? Ink.primary : (hover ? Ink.secondary : Ink.tertiary))
                .frame(width: 30, height: 24)
                .background {
                    if selected { Capsule().fill(Color.white.opacity(0.15)).matchedGeometryEffect(id: "tab", in: namespace) }
                    else if hover { Capsule().fill(Color.white.opacity(0.06)) }
                }
                .overlay(alignment: .topTrailing) { if badge { Circle().fill(badgeColor).frame(width: 5, height: 5).offset(x: -5, y: 4) } }
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: hover)
        .help(tab.title)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var badge: Bool {
        switch tab {
        case .focus: return Activities.shared.hasTimer && !selected
        case .shelf: return !Activities.shared.files.isEmpty && !selected
        case .alerts: return (LiveCenter.shared.alarmRinging || LiveCenter.shared.alarmDate != nil) && !selected
        case .media: return MediaModel.shared.playing && !selected
        default: return false
        }
    }
    private var badgeColor: Color {
        switch tab {
        case .alerts: return Ink.alarm
        case .media: return MediaModel.shared.accent
        default: return Ink.focus
        }
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

// MARK: - Shared pieces

struct AppIconView: View {
    var icon: NSImage?
    var fallback: NSImage?
    var size: CGFloat
    var body: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable().interpolation(.high) }
            else if let fallback { Image(nsImage: fallback).resizable().scaledToFill().clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)) }
            else { Image(systemName: "music.note").font(.system(size: size * 0.6, weight: .semibold)).foregroundStyle(Ink.secondary) }
        }
        .frame(width: size, height: size)
    }
}

struct ArtworkView: View {
    var image: NSImage?
    var appIcon: NSImage?
    var size: CGFloat
    var radius: CGFloat = 12
    var badge = true
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        if let appIcon { Image(nsImage: appIcon).resizable().frame(width: size * 0.55, height: size * 0.55) }
                        else { Image(systemName: "music.note").font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(Ink.tertiary) }
                    }
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
            if badge, image != nil, let appIcon {
                Image(nsImage: appIcon).resizable().interpolation(.high)
                    .frame(width: size * 0.36, height: size * 0.36)
                    .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                    .offset(x: size * 0.1, y: size * 0.1)
            }
        }
    }
}

struct FileIcon: View {
    let url: URL
    var size: CGFloat
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high).frame(width: size, height: size)
    }
}

struct PrivateCard: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "eye.slash.fill").font(.system(size: 20)).foregroundStyle(Ink.tertiary)
            Text("Hidden while Privacy is on").font(.system(size: 13, weight: .semibold))
            Button("Show") { withAnimation(Motion.smooth) { Activities.shared.privacy = false } }.buttonStyle(ChipButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptyCard: View {
    var symbol: String
    var title: String
    var detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(Ink.secondary)
                .frame(width: 52, height: 52).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.fill))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let actionTitle, let action { Button(actionTitle, action: action).buttonStyle(ChipButtonStyle()) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
