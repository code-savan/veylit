// How the island is coloured: its text, and how much of what's behind it shows through.

import AppKit
import SwiftUI

@MainActor @Observable
final class IslandLook {
    static let shared = IslandLook()

    /// The colour of the island's text and icons, as six hex digits.
    var textHex: String { didSet { P.set(textHex, "islandTextColor") } }
    /// Clear instead of black or glass.
    var seeThrough: Bool { didSet { P.set(seeThrough, "islandSeeThrough") } }
    /// How black a see-through island is: 0 is clear, 1 is solid.
    var opacity: Double { didSet { P.set(opacity, "islandOpacity") } }

    static let white = "FFFFFF"

    init() {
        let saved = P.defaults.string(forKey: "islandTextColor") ?? ""
        textHex = Self.color(hex: saved) == nil ? Self.white : saved
        seeThrough = P.bool("islandSeeThrough", false)
        opacity = max(0, min(1, P.double("islandOpacity", 0.5)))
    }

    var text: Color {
        get { Self.color(hex: textHex) ?? .white }
        set { textHex = Self.hex(newValue) ?? textHex }
    }

    static func color(hex: String) -> Color? {
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let n = Int(hex, radix: 16) else { return nil }
        return Color(.sRGB, red: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }

    static func hex(_ color: Color) -> String? {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

// MARK: - Text colour

private struct IslandInkKey: EnvironmentKey { static let defaultValue = Color.white }

extension EnvironmentValues {
    /// White everywhere except in the island, where people choose it.
    var islandInk: Color {
        get { self[IslandInkKey.self] }
        set { self[IslandInkKey.self] = newValue }
    }
}

/// A shade of the text colour, or a colour that always stays the same.
/// The same controls are used in the island and in other windows, so the colour comes from where they're shown.
enum InkShade: ShapeStyle {
    case text(Double)
    case color(Color)
    func resolve(in environment: EnvironmentValues) -> Color {
        switch self {
        case .text(let strength): return strength == 1 ? environment.islandInk : environment.islandInk.opacity(strength)
        case .color(let color): return color
        }
    }
}

// MARK: - Settings

struct ColourSection: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        @Bindable var look = IslandLook.shared
        Section("Colours") {
            LabeledContent("Text colour") {
                HStack {
                    if look.textHex != IslandLook.white { Button("Reset") { look.textHex = IslandLook.white } }
                    ColorPicker("Text colour", selection: $look.text, supportsOpacity: false).labelsHidden()
                }
            }
            .onChange(of: look.textHex) { _, _ in show() }
            Toggle("See-through background", isOn: $look.seeThrough)
                .onChange(of: look.seeThrough) { _, _ in show() }
            if look.seeThrough {
                LabeledContent("Opacity") {
                    HStack {
                        Slider(value: $look.opacity, in: 0...1) { _ in show() }.frame(width: 160)
                            .accessibilityLabel("Opacity")
                        Text("\(Int((look.opacity * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
            }
            Text(look.seeThrough && reduceTransparency
                 ? "Reduce Transparency is on in System Settings, so the island stays solid."
                 : "If the text is hard to read, pick another colour or raise the opacity. On a Mac with a notch, the camera area is always black.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    /// Opens the island, so the change can be seen.
    private func show() { IslandController.shared?.open(IslandModel.shared.tab, pinned: false) }
}
