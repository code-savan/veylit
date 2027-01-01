// The island itself: one surface that morphs between three states.
//
//   compact  — sits in the menu bar. Live activities sit in two "wings"
//              either side of the (real or virtual) notch.
//   peek     — grows a little to say something (new song, a device, a
//              notice), then settles back without being asked.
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let model = IslandModel.shared
        let mode = model.displayMode
        let size = model.targetSize
        let shape = IslandShape(flare: model.flare, radius: model.cornerRadius)
        let anim = Motion.pick(mode == .compact ? Motion.shrink : Motion.grow)

        ZStack(alignment: .top) {
            switch mode {
            case .compact:
                ZStack(alignment: .top) {
                    CompactContent()
                    if PetStage.shared.onStage {
                        PetIsland(kind: PetStage.shared.kind).padding(.horizontal, model.flare)
                            .frame(width: size.width, height: size.height).allowsHitTesting(false).transition(.opacity)
                    }
                }
                .transition(.materialize)
            case .peek where model.songAroundNotch: SongAroundNotch().transition(.materialize)
            case .peek: PeekContent().transition(.materialize)
            case .expanded: ExpandedContent().transition(.materialize)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .background { surface(shape, mode: mode) }
        .clipShape(shape)
        .overlay { rim(shape, mode: mode) }
        .shadow(color: .black.opacity(shadowOpacity(mode)), radius: mode == .compact ? 8 : 26, y: mode == .compact ? 3 : 12)
        .scaleEffect(model.hovering && mode == .compact && !Motion.reduceMotion ? 1.06 : 1, anchor: .top)
        .offset(x: model.nudge)
        .padding(.top, model.topInset)
        .contentShape(shape)
        .onTapGesture { if mode != .expanded { IslandController.shared?.expand(pinned: true) } }
        .onDrop(of: DroppedFiles.types, delegate: IslandDropDelegate(width: size.width))
        .animation(anim, value: size)
        .animation(anim, value: mode)
        .animation(anim, value: model.topInset)
        .animation(Motion.pick(Motion.snappy), value: model.hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Veylit island")
    }

    private func shadowOpacity(_ mode: IslandMode) -> Double {
        if mode != .compact { return 0.42 }
        return IslandModel.shared.style == .floating ? 0.28 : 0
    }

    @ViewBuilder private func surface(_ shape: IslandShape, mode: IslandMode) -> some View {
        let style = IslandModel.shared.style
        if style == .notch || (style == .glass && mode == .compact) || reduceTransparency {
            shape.fill(Color.black)
        } else {
            ZStack(alignment: .top) {
                BlackGlass(shape: shape, density: mode == .compact ? 0.78 : 0.66)
                // In the glass style the top stays black so it melts into the notch.
                if style == .glass {
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: IslandModel.shared.geometry.barHeight + 18)
                }
            }
        }
    }

    @ViewBuilder private func rim(_ shape: IslandShape, mode: IslandMode) -> some View {
        let style = IslandModel.shared.style
        if IslandModel.shared.dropTargeted {
            shape.stroke(Color.white.opacity(0.55), lineWidth: 1.5)
        } else if style == .notch {
            if mode == .expanded {
                // Shows the edge over a dark app, and fades out at the top so it never outlines the notch.
                let model = IslandModel.shared
                shape.stroke(LinearGradient(colors: [.clear, .white.opacity(0.18)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: model.expandedTop / model.targetSize.height)), lineWidth: 0.5)
            } else {
                shape.stroke(Color.white.opacity(mode == .compact ? 0 : 0.07), lineWidth: 0.5)
            }
        } else if !(style == .glass && mode == .compact) {
            shape.stroke(LinearGradient(colors: [Color.white.opacity(style == .glass ? 0.04 : 0.28), Color.white.opacity(0.1), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
        }
    }
}

// MARK: - Compact

struct CompactContent: View {
    static let coverSize: CGFloat = 18

    var body: some View {
        let model = IslandModel.shared
        let kind = model.compactKind
        let wing = model.restingWing(for: kind)
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                if model.showsShelf(for: kind) { ShelfIcons(kind: kind).transition(pop) } else { leading(kind) }
                Spacer(minLength: 0)
            }
                .padding(.leading, model.restingPadding).frame(width: wing, alignment: .leading).clipped()
            center(kind).frame(width: model.restingBaseWidth).clipped()
            HStack(spacing: 0) { Spacer(minLength: 0); trailing(kind) }
                .padding(.trailing, model.restingPadding).frame(width: wing).clipped()
        }
        .padding(.horizontal, model.flare)
        .frame(height: model.restHeight)
        .foregroundStyle(Ink.primary)
        .background {
            if kind == .hud, model.hud == .battery, model.hudCharging, P.livingLightPower {
                LiquidLevel(level: model.hudValue).transition(.opacity)
            }
        }
        .clipped()
        .animation(Motion.pick(Motion.morph), value: kind)
    }

    private var pop: AnyTransition { .scale(scale: 0.4).combined(with: .opacity) }

    @ViewBuilder private func leading(_ kind: CompactKind) -> some View {
        let media = MediaModel.shared
        switch kind {
        case .media:
            // The cover says what's playing; the app icon stands in when there's no real artwork.
            if let art = media.artwork, !media.artworkIsIcon {
                ArtworkView(image: art, size: Self.coverSize, radius: 4.5, badge: false).transition(pop)
            } else {
                AppIconView(icon: media.icon, fallback: media.artwork, size: 17).transition(pop)
            }
        case .hud:
            Image(systemName: hudSymbol, variableValue: IslandModel.shared.hud == .volume ? IslandModel.shared.hudValue : nil).font(.system(size: 12, weight: .semibold))
                .contentTransition(.symbolEffect(.replace)).frame(width: 20).transition(pop)
        case .echo:
            switch IslandModel.shared.echo {
            case .copied(let item) where item.showsPicture: ClipThumb(item: item, size: 18, radius: 4.5).id(item.id).transition(pop)
            case .copied(let item):
                Image(systemName: item.symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(item.kindTint).transition(pop)
            case .undone(let action): RecentIcon(action: action).frame(width: 18, height: 18).id(action.id).transition(pop)
            case nil: EmptyView()
            }
        case .timer:
            ProgressRing(progress: Activities.shared.progress, tint: Ink.focus, lineWidth: 2.4).frame(width: 14, height: 14).transition(pop)
        case .activity:
            if let a = LiveCenter.shared.activities.first {
                Image(systemName: a.symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.focus).transition(pop)
            }
        case .alarm:
            Image(systemName: "alarm.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.alarm)
                .symbolEffect(.pulse, options: .repeating)
        case .drop:
            DropCompactLeading().transition(pop)
        case .meeting:
            Image(systemName: "calendar").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(CalendarModel.shared.color).transition(pop)
        case .task:
            Image(systemName: "circle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.focus)
        case .privacy:
            if IslandModel.shared.geometry.hasNotch {
                Image(systemName: "eye.slash.fill").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Ink.tertiary)
            }
        case .idle, .shelf:
            EmptyView()
        }
    }

    @ViewBuilder private func trailing(_ kind: CompactKind) -> some View {
        let model = IslandModel.shared
        switch kind {
        case .media:
            PlaybackBars(width: 16, height: 12).transition(pop)
        case .hud:
            if model.hud == .battery {
                Text("\(Int((model.hudValue * 100).rounded()))%").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(model.hudCharging ? Ink.focus : Ink.primary)
            } else {
                HUDBar(value: model.hudValue).frame(width: 34, height: 4)
            }
        case .echo:
            if let tab = model.echo?.tab {
                Image(systemName: tab.symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(tab == .recent ? Ink.undo : Ink.focus)
                    .id(tab).transition(pop)
            }
        case .timer:
            Text(Activities.shared.completed ? "Done" : Activities.shared.timerText)
                .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(Activities.shared.paused > 0 ? Ink.secondary : Ink.focus)
                .contentTransition(.numericText(countsDown: true))
        case .activity:
            if let a = LiveCenter.shared.activities.first {
                Text(a.shortValue).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(Ink.focus).contentTransition(.numericText())
            }
        case .alarm:
            Waveform(playing: true, color: Ink.alarm, bars: 3).frame(width: 14, height: 12)
        case .task:
            if model.geometry.hasNotch {
                Text(Activities.shared.task).font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(Ink.secondary)
            } else {
                Button { withAnimation(Motion.smooth) { Activities.shared.taskPinned = false } } label: {
                    Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold))
                }.buttonStyle(IconButtonStyle(size: 18)).help("Done")
            }
        case .drop:
            DropCompactTrailing().transition(pop)
        case .meeting:
            Text(CalendarModel.shared.minutesAway.map { $0 == 0 ? "Now" : "\($0)m" } ?? "").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(Ink.secondary).contentTransition(.numericText(countsDown: true))
        case .shelf:
            Image(systemName: IslandTab.shelf.symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.shelf).transition(pop)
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
                Text(Activities.shared.task).font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(Ink.primary).padding(.horizontal, 4)
            case .meeting:
                Text(CalendarModel.shared.title ?? "").font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(Ink.primary).padding(.horizontal, 4)
            case .idle where P.idleClock:
                TimelineView(.everyMinute) { ctx in
                    Text(ctx.date, format: .dateTime.hour().minute()).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Ink.secondary)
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
            return "speaker.wave.3.fill"
        case .brightness: return model.hudValue < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .battery: return model.hudCharging ? "bolt.fill" : SystemModel.shared.batterySymbol
        case .none: return "circle"
        }
    }
}

/// The newest files on the Shelf, then how many more there are.
private struct ShelfIcons: View {
    let kind: CompactKind
    var body: some View {
        let files = Activities.shared.files, (icons, more) = IslandModel.shared.shelfFit(for: kind)
        HStack(spacing: IslandModel.shelfSpacing) {
            ForEach(files.suffix(icons), id: \.self) { url in
                FileIcon(url: url, size: IslandModel.shelfIconSize).transition(.scale(scale: 0.4).combined(with: .opacity))
            }
            if more > 0 {
                Text("+\(more)").font(Font(IslandModel.shelfMoreFont)).fixedSize()
                    .foregroundStyle(Ink.secondary).contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(files.count) file\(files.count == 1 ? "" : "s") on the Shelf")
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
            if model.style != .floating { Color.clear.frame(height: model.geometry.barHeight) }
            Group {
                if model.peek == .privacy { PrivacyPeekRow() }
                else if let notice = LiveCenter.shared.visible { NoticeRow(notice: notice) }
                else if model.peek == .device { DevicePeekRow() }
                else if model.peek == .activity, let a = LiveCenter.shared.activities.first { ActivityRow(activity: a, compact: true) }
                else if model.peek == .shelf { ShelfPeekRow() }
                else if model.peek == .drop { DropPeekRow() }
                else { TrackPeekRow() }
            }
            .padding(.horizontal, Space.xl + model.flare)
            .frame(height: 60)
        }
        .foregroundStyle(Ink.primary)
    }
}

private struct TrackPeekRow: View {
    var body: some View {
        let media = MediaModel.shared
        HStack(spacing: Space.m) {
            ArtworkView(image: media.picture, appIcon: media.icon, size: 38, radius: 9, badge: false, glow: true)
            VStack(alignment: .leading, spacing: 1) {
                Text(media.displayTitle).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(media.displayArtist).font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            PlaybackBars(width: 20, height: 16)
        }
    }
}

/// A new song with its cover and sound bars either side of the notch, and its title just below.
private struct SongAroundNotch: View {
    @State private var grown = Motion.reduceMotion

    var body: some View {
        let model = IslandModel.shared, media = MediaModel.shared
        let height = model.targetSize.height, cover = IslandModel.songCover(in: height)
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                ArtworkView(image: media.picture, appIcon: media.icon, size: cover, radius: cover * 0.22, badge: false)
                    .scaleEffect(grown ? 1 : CompactContent.coverSize / cover, anchor: .topLeading)
                Spacer(minLength: 0)
                PlaybackBars(width: 20, height: 16)
            }
            .padding(.leading, Space.m).padding(.trailing, Space.xl)
            .frame(height: height)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    title
                    Text(media.displayArtist).font(.system(size: 12)).foregroundStyle(Ink.secondary)
                }
                title
            }
            .lineLimit(1)
            .frame(width: model.geometry.notchWidth, height: 20)
            .padding(.top, model.geometry.barHeight)
        }
        .padding(.horizontal, model.flare)
        .foregroundStyle(Ink.primary)
        .onAppear { withAnimation(Motion.grow) { grown = true } }
    }

    private var title: some View { Text(MediaModel.shared.displayTitle).font(.system(size: 12, weight: .semibold)) }
}

private struct NoticeRow: View {
    let notice: LiveNotice
    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: notice.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(notice.tint)
                .frame(width: 36, height: 36).background(Circle().fill(notice.tint.opacity(0.18)))
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(notice.detail).font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if notice.kind == "alarm" {
                Button("Stop") { LiveCenter.shared.stopAlarm() }.buttonStyle(ChipButtonStyle(prominent: true, tint: Ink.alarm))
            }
        }
    }
}

private struct PrivacyPeekRow: View {
    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "eye.slash.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.primary)
                .frame(width: 36, height: 36).background(Circle().fill(Ink.fill))
            VStack(alignment: .leading, spacing: 1) {
                Text(Activities.shared.privacy ? "Privacy on" : "Privacy off").font(.system(size: 13, weight: .semibold))
                Text(PrivacyGuard.shared.reason.map { "\($0) · titles and notes hidden" } ?? "Titles and notes hidden")
                    .font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer()
        }
    }
}

private struct ShelfPeekRow: View {
    var body: some View {
        let files = Activities.shared.files
        HStack(spacing: Space.m) {
            if let last = files.last { FileIcon(url: last, size: 32) }
            VStack(alignment: .leading, spacing: 1) {
                Text("Added to Shelf").font(.system(size: 13, weight: .semibold))
                Text(files.last?.lastPathComponent ?? "").font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer()
        }
    }
}

struct ActivityRow: View {
    let activity: LiveActivity
    var compact = false
    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: activity.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.focus)
                .frame(width: 36, height: 36).background(Circle().fill(Ink.focus.opacity(0.16)))
                .overlay(alignment: .bottomTrailing) {
                    if activity.source == .iphone {
                        Image(systemName: "iphone").font(.system(size: 8, weight: .bold)).foregroundStyle(Ink.primary)
                            .frame(width: 15, height: 15).background(Circle().fill(Color(white: 0.2))).offset(x: 3, y: 3)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(activity.app).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.tertiary).lineLimit(1)
                Text(activity.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if !activity.detail.isEmpty && !compact {
                    Text(activity.detail).font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let p = activity.progress {
                ProgressRing(progress: p, tint: Ink.focus, lineWidth: 3).frame(width: 24, height: 24)
            } else {
                Text(activity.shortValue).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Ink.focus)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if activity.source == .iphone { IPhoneActivityBridge.shared.openIPhoneMirroring() } }
    }
}

// MARK: - Expanded

struct ExpandedContent: View {
    var body: some View {
        let model = IslandModel.shared
        VStack(spacing: 0) {
            IslandHeader().frame(height: model.headerHeight).padding(.top, model.expandedTop - model.headerHeight)
            ZStack {
                if model.dropTargeted && P.drop {
                    DragTargets().transition(.materialize)
                } else {
                card(model.tab)
                    .id(model.tab)
                    .transition(.asymmetric(
                        insertion: .move(edge: model.tabForward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: model.tabForward ? .leading : .trailing).combined(with: .opacity)))
                }
            }
            .frame(height: model.expandedContentHeight)
            .padding(.top, Space.cardTop)
            .clipped()
            TipLine()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, model.cardInset + model.flare)
        .foregroundStyle(Ink.primary)
    }

    @ViewBuilder private func card(_ tab: IslandTab) -> some View {
        if Activities.shared.privacy && [.today, .recent, .spaces, .clips].contains(tab) {
            PrivateCard()
        } else {
            switch tab {
            case .media: MediaCard()
            case .today: TodayCard()
            case .focus: FocusCard()
            case .spaces: SpacesCard()
            case .shelf: ShelfCard()
            case .drop: DropCard()
            case .recent: RecentCard()
            case .clips: ClipsCard()
            case .devices: DevicesCard()
            case .help: Help.Card()
            }
        }
    }
}

/// Tabs on the left, tools on the right, and the notch between them unless they sit below it.
struct IslandHeader: View {
    var body: some View {
        let side = IslandModel.shared.headerSide
        HStack(spacing: 0) {
            TabBar().frame(width: side, alignment: .leading)
            Spacer(minLength: IslandModel.headerGap)
            HeaderTools().frame(width: side, alignment: .trailing)
        }
    }
}

private struct HeaderTools: View {
    var body: some View {
        let model = IslandModel.shared
        HStack(spacing: 2) {
            StatusButton(selected: model.tab == .devices)
            if model.modules.contains(.notes) {
                Button { NoteWindow.shared.show() } label: {
                    Image(systemName: "square.and.pencil").font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.secondary)
                }
                .buttonStyle(IconButtonStyle(size: 28))
                .help("Open a note (⌃⌥N)").accessibilityLabel("Open a note")
            }
            Button { withAnimation(Motion.snappy) { model.pinned.toggle() } } label: {
                Image(systemName: model.pinned ? "pin.fill" : "pin").font(.system(size: 14, weight: .semibold))
                    .rotationEffect(.degrees(model.pinned ? 0 : 40))
                    .foregroundStyle(model.pinned ? Ink.primary : Ink.secondary)
            }
            .buttonStyle(IconButtonStyle(size: 28))
            .help(model.pinned ? "Unpin" : "Keep open")
            Menu {
                Button("Shortcuts and Gestures") { IslandController.shared?.open(.help) }
                Divider()
                Button("Settings…") { AppDelegate.shared?.openSettings() }.keyboardShortcut(",", modifiers: .command)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).foregroundStyle(model.tab == .help ? Ink.primary : Ink.secondary)
                    .frame(width: 28, height: 28).contentShape(Circle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("More").accessibilityLabel("More")
        }
    }
}

/// A segmented tab bar. One tab at a time says its name: the one the pointer stopped on, or else the open one.
private struct TabBar: View {
    @Namespace private var ns
    @State private var names = TabNames()
    private static let space = "tabs"
    var body: some View {
        let model = IslandModel.shared
        let named = names.named(open: model.tab)
        HStack(spacing: 2) {
            ForEach(model.bar) { tab in
                TabPill(tab: tab, selected: model.tab == tab, hover: names.hovered == tab, named: named == tab, namespace: ns) { names.picked(); model.select(tab) }
                    .onContinuousHover(coordinateSpace: .named(Self.space)) { if case .active(let p) = $0 { names.moved(to: p, over: tab, now: CACurrentMediaTime()) } }
            }
        }
        .padding(2)
        .background(Capsule().fill(Ink.well))
        .coordinateSpace(.named(Self.space))
        .onHover { if !$0 { names.left() } }
        .task(id: names.pointer) {
            guard names.pointer != nil, (try? await Task.sleep(for: .seconds(HoverIntent.pause))) != nil else { return }
            names.waited(now: CACurrentMediaTime())
        }
        .animation(Motion.pick(Motion.snappy), value: [names.hovered, named])
    }
}

/// Which tab says its name. A name takes room and moves the other tabs, so it only opens where the pointer stops.
struct TabNames {
    private(set) var hovered: IslandTab?
    private(set) var pointer: CGPoint?
    private var stopped: IslandTab?
    private var intent = HoverIntent()

    func named(open: IslandTab) -> IslandTab { stopped ?? open }

    /// `p` is measured in the whole bar, because the tabs themselves move.
    mutating func moved(to p: CGPoint, over tab: IslandTab, now: Double) {
        if tab != hovered { intent = HoverIntent() }
        hovered = tab; pointer = p
        if intent.wants(p, across: -.infinity ... .infinity, top: .infinity, peeking: false, now: now) { stopped = tab }
    }
    /// A pointer that has stopped says nothing more, so this asks again for it.
    mutating func waited(now: Double) {
        if let hovered, let pointer { moved(to: pointer, over: hovered, now: now) }
    }
    mutating func picked() { stopped = nil; intent = HoverIntent() }
    mutating func left() { self = TabNames() }
}

private struct TabPill: View {
    let tab: IslandTab
    let selected: Bool
    let hover: Bool
    let named: Bool
    let namespace: Namespace.ID
    let pick: () -> Void
    var body: some View {
        let model = IslandModel.shared
        Button(action: pick) {
            HStack(spacing: 5) {
                Image(systemName: tab.symbol).symbolRenderingMode(tab == .focus ? .monochrome : .hierarchical).font(.system(size: 15, weight: .medium))
                if named {
                    Text(tab.title).font(Font(IslandModel.tabFont)).lineLimit(1).fixedSize()
                        .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                }
            }
            .foregroundStyle(selected || hover ? Ink.primary : Ink.secondary)
            .frame(width: model.tabWidth + (named ? model.nameWidth : 0), height: 28)
            .background {
                if selected { Capsule().fill(Ink.selected).matchedGeometryEffect(id: "tab", in: namespace) }
                else if hover { Capsule().fill(Ink.fill) }
            }
            .overlay(alignment: .topTrailing) { if badge { Circle().fill(badgeColor).frame(width: 5, height: 5).offset(x: -1, y: 2) } }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var badge: Bool {
        guard !selected else { return false }
        switch tab {
        case .focus: return Activities.shared.hasTimer
        case .shelf: return !Activities.shared.files.isEmpty
        case .today: return LiveCenter.shared.alarmRinging || !LiveCenter.shared.activities.isEmpty || LiveCenter.shared.alarmDate != nil
        case .media: return MediaModel.shared.playing
        default: return false
        }
    }
    private var badgeColor: Color {
        switch tab {
        case .today: return LiveCenter.shared.alarmRinging ? Ink.alarm : Ink.focus
        case .media: return MediaModel.shared.accent
        default: return Ink.focus
        }
    }
}

/// Battery and connected headphones; opens the Devices card.
private struct StatusButton: View {
    let selected: Bool
    @State private var hover = false
    var body: some View {
        let sys = SystemModel.shared
        let audio = DevicesModel.shared.connectedAudio
        Button { IslandModel.shared.select(selected ? .home : .devices) } label: {
            HStack(spacing: 6) {
                if let audio {
                    Image(systemName: audio.symbol).font(.system(size: 11, weight: .semibold))
                        .help(audio.name + (audio.lowest.map { " · \($0)%" } ?? ""))
                }
                if sys.hasBattery {
                    let tint = sys.batteryLevel <= 20 && !sys.plugged ? Color.red : (sys.plugged ? Ink.focus : nil)
                    Text("\(sys.batteryLevel)%").monospacedDigit().lineLimit(1).fixedSize()
                        .foregroundStyle(audio == nil ? (selected ? Ink.primary : Ink.secondary) : tint ?? (selected ? Ink.primary : Ink.secondary))
                    // With headphones on there's only room for one picture, so the number carries the colour.
                    if audio == nil {
                        Image(systemName: sys.batterySymbol).font(.system(size: 12)).symbolRenderingMode(.hierarchical).foregroundStyle(tint ?? Ink.secondary)
                    }
                } else if audio == nil {
                    Image(systemName: "headphones").font(.system(size: 11, weight: .semibold))
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(selected ? Ink.primary : Ink.secondary)
            .padding(.horizontal, 9).frame(height: 30)
            .background(Capsule().fill(selected ? Ink.selected : (hover ? Ink.fillHover : Ink.well)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: hover)
        .help("Devices and battery")
        .accessibilityLabel("Devices and battery")
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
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
    var glow = false
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            art
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
                .background {
                    // The artwork's own colours bleed softly behind it, like Apple Music.
                    if glow, let image {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: size, height: size)
                            .blur(radius: size * 0.32).opacity(0.55).offset(y: size * 0.08)
                    }
                }
            if badge, image != nil, let appIcon {
                Image(nsImage: appIcon).resizable().interpolation(.high)
                    .frame(width: size * 0.36, height: size * 0.36)
                    .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                    .offset(x: size * 0.1, y: size * 0.1)
            }
        }
    }

    @ViewBuilder private var art: some View {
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
}

struct FileIcon: View {
    /// Reading an icon from disk on every redraw is slow, so each is read once.
    @MainActor private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 200; return c }()
    @MainActor private static func icon(_ url: URL) -> NSImage {
        let key = url.path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        if FileManager.default.fileExists(atPath: url.path) { cache.setObject(image, forKey: key) }
        return image
    }
    let url: URL
    var size: CGFloat
    var body: some View {
        Image(nsImage: Self.icon(url)).resizable().interpolation(.high).frame(width: size, height: size)
    }
}

struct PrivateCard: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "eye.slash.fill").font(.system(size: 20)).foregroundStyle(Ink.tertiary)
            Text(PrivacyGuard.shared.reason.map { "Hidden during \($0.lowercased())" } ?? "Hidden while Privacy is on").font(.system(size: 13, weight: .semibold))
            Button("Show") { PrivacyGuard.shared.manualToggle(); withAnimation(Motion.smooth) { Activities.shared.privacy = false } }.buttonStyle(ChipButtonStyle())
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
        HStack(spacing: Space.l) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(Ink.secondary)
                .frame(width: 52, height: 52).background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Ink.fill))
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
