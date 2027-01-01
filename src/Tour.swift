// The first-run tour: seven cards at most. Each one shows its feature moving, and
// has one thing to try for real or one thing to switch on.

import AppKit
import SwiftUI

@MainActor
enum Tour {
    private static var window: NSWindow?
    fileprivate static let size = CGSize(width: 560, height: 604)

    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Welcome to Veylit"
            w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.managed, .fullScreenNone]
            window = w
        }
        window?.contentView = NSHostingView(rootView: TourView())
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.close(); window?.contentView = nil }

    /// Debug helper: render one step to a PNG, `after` seconds into its animation.
    static func snapshot(to path: String, step: Int, after: Double = 1.6, scene: TourScene? = nil) {
        let host = NSHostingView(rootView: TourView(step: step, playing: scene ?? TourScene.opening))
        window?.contentView = host
        DispatchQueue.main.asyncAfter(deadline: .now() + after) {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}

extension Tour {
    /// Debug helper: draw moments of a scene to PNGs. Also how the website's pictures are made.
    static func frames(of scene: TourScene, at times: [Double], to folder: String, scale: CGFloat) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for (i, t) in times.enumerated() {
            autoreleasepool {
                let r = ImageRenderer(content: TourFrame(scene: scene, t: t)); r.scale = scale
                guard let image = r.cgImage else { return }
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(format: "%@/%@-%04d.png", folder, scene.rawValue, i)))
            }
        }
    }
}

struct TourStep {
    enum Extra { case button(String, @MainActor () -> Void), drop, desktops, start, everything, pet }
    let scene: TourScene, title: String, detail: String, extra: Extra

    @MainActor static var all: [TourStep] { [
        TourStep(scene: TourScene.opening, title: "Your notch does things now",
                 detail: "Rest the pointer at the top of the screen, or press ⌃⌥Space. Your tasks, copies and files live there.",
                 extra: .button("Open It") { IslandController.shared?.open(IslandModel.shared.tab) }),
        TourStep(scene: .send, title: "Send to Windows and Android",
                 detail: "Drag files onto the notch and pick a PC, or scan the code with a phone. Nothing to install on the other side.",
                 extra: .drop),
        TourStep(scene: .copies, title: "Nothing gets lost",
                 detail: "⌃⌥V opens a window with everything you copied today. ⌃⌥Z brings back an app you closed or a file you moved." + (P.notes ? " ⌃⌥N opens a note." : ""),
                 extra: .button("Show Clipboard") { ClipboardController.shared.show() }),
        TourStep(scene: .desktops, title: "Move windows between desktops",
                 detail: "Drag a window to the notch and drop it on another desktop.",
                 extra: .desktops),
        TourStep(scene: .login, title: "There when your Mac wakes up",
                 detail: "Two small choices. You can change both in Settings.",
                 extra: .start),
        TourStep(scene: TourScene.opening, title: "And all of this is in there", detail: "", extra: .everything),
        TourStep(scene: TourScene.opening, title: "One last thing: keep a pet",
                 detail: "It plays in the notch when nothing's happening, and strolls past while your music plays. Change your mind any time in Settings.",
                 extra: .pet),
    ].filter { $0.scene.module?.isOn ?? true } }
}

private struct TourView: View {
    @State var step = 0
    @State var playing: TourScene = TourScene.opening
    @State private var forward = true
    @State private var pet = P.pet
    var body: some View {
        let steps = TourStep.all, s = steps[min(step, steps.count - 1)], last = step == steps.count - 1
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                switch s.extra {
                case .pet: PetTourStage(chosen: pet)
                case .everything: TourStage(scene: playing)
                default: TourStage(scene: s.scene)
                }
                Text(s.title).font(.system(size: 22, weight: .bold)).padding(.top, 20)
                if case .everything = s.extra { Everything(playing: $playing).padding(.top, 14) }
                else {
                    Text(s.detail).font(.system(size: 13.5)).lineSpacing(2).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(width: 440).fixedSize(horizontal: false, vertical: true).padding(.top, 7)
                    extra(s.extra).padding(.top, 16)
                }
            }
            .id(step)
            .transition(Motion.reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(x: forward ? 24 : -24)), removal: .opacity.combined(with: .offset(x: forward ? -24 : 24))))
            Spacer(minLength: 22)
            HStack {
                HStack(spacing: 6) {
                    ForEach(steps.indices, id: \.self) { i in
                        Capsule().fill(Color.primary.opacity(i == step ? 0.7 : 0.18)).frame(width: i == step ? 16 : 6, height: 6)
                    }
                }
                .accessibilityElement().accessibilityLabel("Step \(step + 1) of \(steps.count)")
                Spacer()
                if step > 0 { Button("Back") { go(-1) }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 8) }
                else { Button("Skip") { Tour.close() }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 8) }
                Button(last ? "Start Using Veylit" : "Next") { if last { Tour.close() } else { go(1) } }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(EdgeInsets(top: 38, leading: 24, bottom: 20, trailing: 24))
        .frame(width: Tour.size.width, height: Tour.size.height)
        .ignoresSafeArea()
    }

    private func go(_ by: Int) {
        forward = by > 0
        withAnimation(Motion.pick(Motion.morph)) { step += by }
    }

    @ViewBuilder private func extra(_ e: TourStep.Extra) -> some View {
        switch e {
        case .button(let name, let run): Button(name) { run() }.buttonStyle(.bordered).controlSize(.large)
        case .drop: if P.drop { Button("Show Drop") { IslandController.shared?.open(.drop) }.buttonStyle(.bordered).controlSize(.large) }
        case .desktops: DesktopsChoice()
        case .start: StartChoices()
        case .pet: PetTourPicker(chosen: $pet)
        case .everything: EmptyView()
        }
    }
}

/// Says plainly whether the tab is on, and what turning it on means.
private struct DesktopsChoice: View {
    @AppStorage("spacesTab") private var on = false
    var body: some View {
        VStack(spacing: 8) {
            ChoiceRow(symbol: "square.grid.2x2.fill", title: on ? "Desktops is on" : "Desktops is off",
                      detail: on ? "Veylit notices when you drag, so it can catch the window." : "Veylit isn't listening for anything. Turn it on if you want it.") {
                Toggle("Desktops", isOn: $on).labelsHidden().toggleStyle(.switch)
                    .onChange(of: on) { _, now in
                        if !now, IslandModel.shared.tab == .spaces { IslandModel.shared.tab = .home }
                        WindowDrag.shared.sync()
                    }
            }
        }
    }
}

private struct StartChoices: View {
    @State private var login = P.launchAtLogin
    @State private var lock = Unlock.Place.clips.on
    var body: some View {
        VStack(spacing: 8) {
            ChoiceRow(symbol: "power", title: "Start with my Mac", detail: "So the notch is never just a notch.") {
                Toggle("Start with my Mac", isOn: $login).labelsHidden().toggleStyle(.switch)
                    .onChange(of: login) { _, now in
                        guard now != P.launchAtLogin else { return }
                        AppDelegate.shared?.syncLaunchAtLogin(now)
                        login = P.launchAtLogin
                    }
            }
            ChoiceRow(symbol: "touchid", title: "Lock my copies", detail: "Touch ID or your password before clipboard history opens.") {
                Toggle("Lock my copies", isOn: $lock).labelsHidden().toggleStyle(.switch)
                    .onChange(of: lock) { _, now in
                        guard now != Unlock.Place.clips.on else { return }
                        Unlock.shared.set(.clips, on: now) { _ in lock = Unlock.Place.clips.on }
                    }
            }
        }
    }
}

private struct ChoiceRow<Control: View>: View {
    let symbol: String, title: String, detail: String
    @ViewBuilder let control: Control
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 24).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 14).padding(.vertical, 9).frame(width: 440)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

/// Everything Veylit does, playing one after another. Pointing at one plays it.
private struct Everything: View {
    @Binding var playing: TourScene
    @State private var chosen = false
    var body: some View {
        VStack(spacing: 14) {
            Text(playing.detail).font(.system(size: 13.5)).foregroundStyle(.secondary).contentTransition(.opacity).lineLimit(1)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 6), spacing: 7) {
                ForEach(TourScene.everything) { one in
                    Button { pick(one) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: one.symbol).font(.system(size: 14, weight: .semibold)).frame(height: 17)
                            Text(one.name).font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(playing == one ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(playing == one ? 0.14 : 0.05)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { if $0 { pick(one) } }
                    .accessibilityLabel("\(one.name). \(one.detail)")
                }
            }
            if Module.enabled.count < Module.allCases.count {
                Text("Music, meetings, notes and sending files are in Settings when you want them.").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        // Each one plays to its end before the next. One they picked plays twice.
        .task(id: playing) {
            guard !Motion.reduceMotion else { return }
            let once = playing.length
            do { try await Task.sleep(for: .seconds(chosen ? once * 2 : once)) } catch { return }
            if !Task.isCancelled {
                chosen = false
                let all = TourScene.everything, i = all.firstIndex(of: playing) ?? 0
                withAnimation(Motion.snappy) { playing = all[(i + 1) % all.count] }
            }
        }
    }
    private func pick(_ one: TourScene) {
        chosen = true
        guard one != playing else { return }
        withAnimation(Motion.pick(Motion.snappy)) { playing = one }
    }
}
