// Veylit design system — motion, surfaces and the small controls every card shares.
//
// Rules this file encodes (from Apple's "Designing Fluid Interfaces"):
//  • Springs everywhere. Critically damped by default; a little bounce only when
//    the island itself grows, because that motion carries "momentum".
//  • Feedback on press, not release (buttons scale on mouse-down).
//  • Hover is a soft highlight, never a jump.
//  • Reduce Motion swaps springs for short cross-fades.

import AppKit
import ImageIO
import SwiftUI

enum Motion {
    /// The island growing into a card. Slight overshoot, like Dynamic Island.
    static let grow = Animation.spring(response: 0.36, dampingFraction: 0.8)
    /// The island settling back. No overshoot — things at rest should be calm.
    static let shrink = Animation.spring(response: 0.3, dampingFraction: 0.94)
    /// Size changes while compact (a new live activity arriving).
    static let morphSpring = Spring(response: 0.32, dampingRatio: 0.86)
    static let morph = Animation.spring(morphSpring)
    /// Small UI responses: tabs, toggles, hover.
    static let snappy = Animation.spring(response: 0.22, dampingFraction: 0.86)
    static let smooth = Animation.spring(response: 0.28, dampingFraction: 1)

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static func pick(_ animation: Animation) -> Animation { reduceMotion ? .easeInOut(duration: 0.18) : animation }
}

enum Ink {
    static let primary = Color.white
    static let secondary = Color.white.opacity(0.68)
    static let tertiary = Color.white.opacity(0.5)
    static let quaternary = Color.white.opacity(0.3)
    static let fill = Color.white.opacity(0.08)
    static let fillHover = Color.white.opacity(0.13)
    static let fillPressed = Color.white.opacity(0.2)
    static let hairline = Color.white.opacity(0.08)
    static let well = Color.white.opacity(0.07)
    static let selected = Color.white.opacity(0.17)
    static let undo = Color(red: 1, green: 0.72, blue: 0.34)          // the light's amber
    static let shelf = Color(red: 0.4, green: 0.66, blue: 1)          // and its blue
    static let focus = Color(red: 0.36, green: 0.86, blue: 0.62)
    static let alarm = Color(red: 1.0, green: 0.62, blue: 0.24)
}

func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
    guard P.haptics else { return }
    NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
}

// MARK: - Island shape

/// The black island. Its top edge is flush with the screen and flares outward
/// with two small concave curves, exactly like the hardware notch, so it reads
/// as part of the display rather than a window sitting on it. Bottom corners
/// are continuous (squircle) curves.
struct IslandShape: Shape {
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, radius) }
        set { flare = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        if flare < 0.5 { return floatingPath(in: rect) }
        let f = max(0, min(flare, rect.width / 4))
        let bodyWidth = rect.width - f * 2
        let r = max(0, min(radius, bodyWidth / 2, (rect.height - f) / 1.05))
        let k: CGFloat = 1.18   // how far the smooth corner reaches along each edge
        let reach = min(r * k, bodyWidth / 2, rect.height - f)
        let c = r * 0.34        // control-point inset: smaller = smoother "squircle"
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f, y: rect.minY + f), control: CGPoint(x: rect.minX + f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.maxY - reach))
        p.addCurve(to: CGPoint(x: rect.minX + f + reach, y: rect.maxY),
                   control1: CGPoint(x: rect.minX + f, y: rect.maxY - c),
                   control2: CGPoint(x: rect.minX + f + c, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - f - reach, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.maxX - f, y: rect.maxY - reach),
                   control1: CGPoint(x: rect.maxX - f - c, y: rect.maxY),
                   control2: CGPoint(x: rect.maxX - f, y: rect.maxY - c))
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.minY + f))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - f, y: rect.minY))
        p.closeSubpath()
        return p
    }

    /// Floating style: all four corners rounded, no flares.
    private func floatingPath(in rect: CGRect) -> Path {
        let r = max(0, min(radius, rect.width / 2, rect.height / 2))
        return Path(roundedRect: rect, cornerSize: CGSize(width: r, height: r), style: .continuous)
    }
}

// MARK: - Surfaces

/// Developer snapshots can't capture live glass, so they can ask for solid surfaces.
enum DebugFlags { nonisolated(unsafe) static var solidGlass = false, notch = false, awake = false }

/// Smoky black glass: you can sense what's behind it, but it reads as black,
/// never tinted by the wallpaper. A faint diagonal sheen and a bright rim make
/// it catch the light like polished obsidian.
struct BlackGlass<S: Shape>: View {
    var shape: S
    /// 0 = clear glass, 1 = solid black.
    var density: Double = 0.66
    var body: some View {
        ZStack {
            if #available(macOS 26, *) {
                // No tint: macOS only applies it fully in the key window, so a click would turn the glass black.
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
            }
            // A neutral black layer removes the wallpaper's colour cast.
            shape.fill(Color(white: 0.02).opacity(density * 0.72))
            // Sheen: light grazing the top-left, a softer echo bottom-right.
            shape.fill(LinearGradient(stops: [
                .init(color: Color.white.opacity(0.10), location: 0),
                .init(color: Color.white.opacity(0.02), location: 0.32),
                .init(color: .clear, location: 0.6),
                .init(color: Color.white.opacity(0.035), location: 1),
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
            shape.fill(RadialGradient(colors: [Color.white.opacity(0.07), .clear], center: UnitPoint(x: 0.22, y: 0), startRadius: 0, endRadius: 220))
        }
    }
}

/// Glass that stays legible over any wallpaper: Liquid Glass on macOS 26,
/// a dark material before that, solid when Reduce Transparency is on. A thin
/// light-catching rim on top gives it thickness.
struct GlassSurface<S: InsettableShape>: View {
    var shape: S
    var tint: Double = 0.38
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        ZStack {
            if reduceTransparency || DebugFlags.solidGlass {
                shape.fill(Color(white: 0.09))
            } else {
                BlackGlass(shape: shape, density: tint)
            }
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.26), Color.white.opacity(0.06), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
        }
    }
}

extension GlassSurface where S == RoundedRectangle {
    init(radius: CGFloat, tint: Double = 0.38) { self.init(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), tint: tint) }
}

// MARK: - Transitions

private struct BlurOpacity: ViewModifier {
    var radius: CGFloat
    var opacity: Double
    var scale: CGFloat
    func body(content: Content) -> some View {
        content.blur(radius: radius).opacity(opacity).scaleEffect(scale, anchor: .top)
    }
}

extension AnyTransition {
    /// Content "materialises" — blur, fade and a touch of scale together.
    static var materialize: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: BlurOpacity(radius: 5, opacity: 0, scale: 0.96), identity: BlurOpacity(radius: 0, opacity: 1, scale: 1))
                .animation(.spring(response: 0.28, dampingFraction: 0.92)),
            removal: .modifier(active: BlurOpacity(radius: 4, opacity: 0, scale: 0.97), identity: BlurOpacity(radius: 0, opacity: 1, scale: 1))
                .animation(.easeOut(duration: 0.09)))
    }
}

// MARK: - Buttons

/// Round icon button: highlight on hover, scale on press (on mouse-down).
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, size: size, filled: filled)
    }
}

private struct IconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let filled: Bool
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        configuration.label
            .foregroundStyle(Ink.primary)
            .frame(width: size, height: size)
            .background(Circle().fill(configuration.isPressed ? Ink.fillPressed : (hover ? Ink.fillHover : (filled ? Ink.fill : .clear))))
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(enabled ? 1 : 0.3)
            .animation(Motion.snappy, value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: hover)
            .onHover { hover = $0 && enabled }
    }
}

/// Text capsule ("chip") button.
struct ChipButtonStyle: ButtonStyle {
    enum Look { case plain, tinted, prominent }
    var look: Look
    init(prominent: Bool = false, tint: Color = .white) { look = prominent ? .prominent : .plain; self.tint = tint }
    /// Coloured text on a hint of the same colour: useful, but not shouting.
    init(tinted: Color) { look = .tinted; tint = tinted }
    var tint: Color
    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, look: look, tint: tint)
    }
}

private struct ChipBody: View {
    let configuration: ButtonStyleConfiguration
    let look: ChipButtonStyle.Look
    let tint: Color
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(look == .prominent ? Color.black : (look == .tinted ? tint : Ink.primary))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(enabled ? 1 : 0.35)
            .animation(Motion.snappy, value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: hover)
            .onHover { hover = $0 && enabled }
    }
    private var fill: Color {
        let down = configuration.isPressed
        switch look {
        case .prominent: return tint.opacity(down ? 0.75 : (hover ? 0.9 : 1))
        case .tinted: return tint.opacity(down ? 0.34 : (hover ? 0.26 : 0.18))
        case .plain: return down ? Ink.fillPressed : (hover ? Ink.fillHover : Ink.fill)
        }
    }
}

// MARK: - Slider

/// A capsule slider that thickens while hovered or dragged and tracks the
/// pointer 1:1. Used for the scrubber and the volume.
struct CapsuleSlider: View {
    var value: Double
    var tint: Color = .white
    var label: String
    var onChange: (Double) -> Void
    var onCommit: ((Double) -> Void)? = nil
    @State private var dragValue: Double?
    @State private var hover = false

    var body: some View {
        GeometryReader { geo in
            let shown = max(0, min(1, dragValue ?? value))
            let active = hover || dragValue != nil
            let height: CGFloat = active ? 7 : 4
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(tint).frame(width: max(height, geo.size.width * shown))
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let v = max(0, min(1, g.location.x / max(1, geo.size.width)))
                    dragValue = v; onChange(v)
                }
                .onEnded { g in
                    let v = max(0, min(1, g.location.x / max(1, geo.size.width)))
                    onCommit?(v); dragValue = nil
                })
            .onHover { hover = $0 }
            .animation(Motion.snappy, value: active)
        }
        .frame(height: 14)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((dragValue ?? value) * 100)) percent")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.05 : -0.05
            let v = max(0, min(1, value + step)); onChange(v); onCommit?(v)
        }
    }
}

// MARK: - Live waveform

/// Only media bars follow these settings. Alarms use Waveform directly.
struct MediaVisualizer: View {
    @AppStorage("showMediaVisualizer") private var show = true
    @AppStorage("stillBrowserVisualizer") private var stillInBrowsers = false
    let width: CGFloat
    let height: CGFloat
    var color: Color? = nil

    var body: some View {
        if show {
            let media = MediaModel.shared
            Waveform(playing: media.playing, color: color ?? media.accent,
                     animate: !(stillInBrowsers && media.isBrowser))
                .frame(width: width, height: height)
        }
    }
}

/// Sound bars that turn into a pause or play button under the pointer.
struct BarsButton<Bars: View>: View {
    let symbol: String, label: String
    var shown = false
    let action: () -> Void
    @ViewBuilder let bars: Bars
    @State private var hover = false

    var body: some View {
        let over = hover || shown
        Button(action: action) {
            bars.opacity(over ? 0 : 1)
                .overlay { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).contentTransition(.symbolEffect(.replace.offUp)).fixedSize().opacity(over ? 1 : 0) }
                .contentShape(Rectangle().inset(by: -IslandModel.barsMargin))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .animation(Motion.snappy, value: over)
        .accessibilityLabel(label)
    }
}

/// The bars of what's playing.
struct PlaybackBars: View {
    @AppStorage("showMediaVisualizer") private var show = true
    let width: CGFloat, height: CGFloat

    var body: some View {
        if show {
            let media = MediaModel.shared, island = IslandModel.shared
            let symbol = media.isStandIn ? "arrow.up.right" : media.playing ? "pause.fill" : "play.fill"
            BarsButton(symbol: symbol, label: media.isStandIn ? "Open \(media.appName)" : media.playing ? "Pause" : "Play",
                       shown: island.mode != .expanded && (island.overBars || island.keepsPaused && !media.playing), action: island.pressBars) {
                MediaVisualizer(width: width, height: height)
            }
        }
    }
}

/// Soft bars that move while audio plays, tinted with the artwork colour.
///
/// Built on Core Animation rather than a SwiftUI timeline: the looping motion
/// is handed to the system render server once, so the app itself does no
/// per-frame work while music plays (this took idle playback from ~9% CPU to ~0).
struct Waveform: NSViewRepresentable {
    var playing: Bool
    var color: Color
    var bars = 4
    var animate = true

    func makeNSView(context: Context) -> WaveformLayerView { WaveformLayerView(bars: bars) }

    func updateNSView(_ view: WaveformLayerView, context: Context) {
        view.update(playing: playing && animate && !context.environment.accessibilityReduceMotion, color: NSColor(color))
        view.setAccessibilityLabel(playing ? "Playing" : "Paused")
    }
}

final class WaveformLayerView: NSView {
    private var barLayers: [CALayer] = []
    private var animating = false
    private var color = NSColor.white

    init(bars: Int) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        for _ in 0..<bars {
            let bar = CALayer()
            bar.backgroundColor = color.cgColor
            bar.transform = CATransform3DMakeScale(1, 0.3, 1)
            layer?.addSublayer(bar)
            barLayers.append(bar)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let n = CGFloat(barLayers.count)
        let w = max(2, min(3, bounds.width / (n * 2)))
        let gap = (bounds.width - w * n) / max(1, n - 1)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, bar) in barLayers.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: w, height: bounds.height)
            bar.position = CGPoint(x: CGFloat(i) * (w + gap) + w / 2, y: bounds.midY)
            bar.cornerRadius = w / 2
        }
        CATransaction.commit()
    }

    func update(playing: Bool, color newColor: NSColor) {
        if newColor != color {
            color = newColor
            CATransaction.begin(); CATransaction.setAnimationDuration(0.4)
            barLayers.forEach { $0.backgroundColor = newColor.cgColor }
            CATransaction.commit()
        }
        guard playing != animating else { return }
        animating = playing
        let patterns: [[CGFloat]] = [[0.35, 1.0, 0.5, 0.85, 0.35], [0.6, 0.3, 0.95, 0.45, 0.6], [0.3, 0.75, 0.4, 1.0, 0.3], [0.8, 0.45, 0.7, 0.3, 0.8], [0.4, 0.9, 0.3, 0.6, 0.4]]
        for (i, bar) in barLayers.enumerated() {
            if playing {
                let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
                a.values = patterns[i % patterns.count]
                a.keyTimes = [0, 0.25, 0.5, 0.75, 1]
                a.calculationMode = .cubic
                a.duration = 0.95 + Double(i) * 0.18
                a.repeatCount = .infinity
                a.beginTime = CACurrentMediaTime() - Double(i) * 0.21
                bar.add(a, forKey: "wave")
            } else {
                // Settle smoothly from wherever the bar is right now.
                let current = (bar.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat) ?? 0.3
                bar.removeAnimation(forKey: "wave")
                let settle = CABasicAnimation(keyPath: "transform.scale.y")
                settle.fromValue = current; settle.toValue = 0.3
                settle.duration = 0.3; settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bar.transform = CATransform3DMakeScale(1, 0.3, 1)
                bar.add(settle, forKey: "settle")
            }
        }
    }
}

// MARK: - Progress ring

struct ProgressRing: View {
    var progress: Double
    var tint: Color
    var lineWidth: CGFloat = 5
    var body: some View {
        ZStack {
            Circle().inset(by: lineWidth / 2).stroke(Color.white.opacity(0.12), lineWidth: lineWidth)
            Circle().inset(by: lineWidth / 2).trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.smooth, value: progress)
        }
    }
}

// MARK: - App mark

/// Veylit's mark: a small island with a light in it. Drawn as vectors so it is
/// crisp at every size and in the menu bar.
struct VeylitGlyph: View {
    var color: Color = .white
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Capsule().stroke(color, lineWidth: max(1.2, w * 0.09))
                    .frame(width: w * 0.92, height: h * 0.5)
                Circle().fill(color).frame(width: h * 0.2, height: h * 0.2).offset(x: w * 0.2)
            }.frame(width: w, height: h)
        }
    }
}

extension NSImage {
    /// Average colour of an image, lifted so it stays legible on black.
    /// Decodes a picture once, off the main thread, at the largest size Veylit ever draws it.
    static func shrunk(_ data: Data, to pixels: Int = 640) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                         kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// True when a picture is nearly the same as an app's icon in the middle, corners ignored.
    /// Chrome sends its logo without the margin its icon has, so the icon is also tried without it.
    func looksLike(_ icon: NSImage) -> Bool {
        func dots(_ image: NSImage, cropped: CGFloat = 0) -> [UInt8]? {
            var px = [UInt8](repeating: 0, count: 16 * 16 * 4)
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            let ok = px.withUnsafeMutableBytes { b -> Bool in
                guard let c = CGContext(data: b.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                c.interpolationQuality = .high; c.draw(cg, in: CGRect(x: 0, y: 0, width: 16, height: 16).insetBy(dx: -cropped, dy: -cropped)); return true
            }
            return ok ? px : nil
        }
        guard let a = dots(self) else { return false }
        return [0, 2.5].contains { margin in
            guard let b = dots(icon, cropped: margin) else { return false }
            var sum = 0
            for y in 4..<12 { for x in 4..<12 { for c in 0..<3 { let i = (y * 16 + x) * 4 + c; sum += abs(Int(a[i]) - Int(b[i])) } } }
            return Double(sum) / (64 * 3) < 34
        }
    }

    func islandAccent() -> NSColor? {
        guard let tiff = tiffRepresentation, let input = CIImage(data: tiff),
              let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
              let output = filter.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(output, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let raw = NSColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        guard let hsb = raw.usingColorSpace(.sRGB) else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        hsb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s < 0.12 { return NSColor(white: 0.92, alpha: 1) }   // greyscale art → soft white
        return NSColor(hue: h, saturation: min(0.75, max(0.42, s * 1.15)), brightness: max(0.82, b), alpha: 1)
    }
}
