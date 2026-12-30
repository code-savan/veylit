// The open island's glass: a click must not turn it black (issue #1), Esc still
// closes it, and tabs switch smoothly.
// Shows the real island for a few seconds, so leave the mouse alone while it runs.
import AppKit
import SwiftUI

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok   \(what)" : "  FAIL \(what)"); if !ok { failures += 1 } }

/// Longest wait between two screen refreshes that reached the main thread.
final class Hitches: NSObject {
    var last = 0.0, worst = 0.0
    @objc func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 { worst = max(worst, (now - last) * 1000) }
        last = now
    }
}

/// GitHub runs the tests on a shared virtual machine, where the same code pauses for longer from one run to the next.
func onVirtualMachine() -> Bool {
    var yes: Int32 = 0, size = MemoryLayout<Int32>.size
    return sysctlbyname("kern.hv_vmm_present", &yes, &size, nil, 0) == 0 && yes == 1
}

MainActor.assumeIsolated {
    guard #available(macOS 26, *) else { print("  skip (no Liquid Glass before macOS 26)"); exit(0) }
    guard CGPreflightScreenCaptureAccess() else { print("  skip (allow Screen Recording for your terminal to run this)"); exit(0) }
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApp.finishLaunching()

    @MainActor func wait(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let e = NSApp.nextEvent(matching: .any, until: min(end, Date().addingTimeInterval(0.01)), inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
        }
    }

    let model = IslandModel.shared
    model.style = .glass
    let island = IslandController(), panel = island.panel
    let back = NSWindow(contentRect: panel.frame, styleMask: .borderless, backing: .buffered, defer: false)
    back.level = .statusBar; back.ignoresMouseEvents = true; back.isReleasedWhenClosed = false

    /// Median brightness of the open card, 0 to 255. The median ignores text and icons.
    @MainActor func brightness() -> Int? {
        let size = model.targetSize, file = NSTemporaryDirectory() + "veylit-glass-\(getpid()).png"
        defer { try? FileManager.default.removeItem(atPath: file) }
        let top = NSScreen.screens[0].frame.maxY - panel.frame.maxY + model.topInset
        let r = CGRect(x: panel.frame.midX - size.width * 0.3, y: top + size.height * 0.45, width: size.width * 0.6, height: size.height * 0.4)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-R", "\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))", file]
        try? p.run(); p.waitUntilExit()
        guard let data = FileManager.default.contents(atPath: file), let rep = NSBitmapImageRep(data: data) else { return nil }
        var all: [Int] = []
        for y in stride(from: 0, to: rep.pixelsHigh, by: 4) { for x in stride(from: 0, to: rep.pixelsWide, by: 4) {
            if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) { all.append(Int((c.redComponent * 0.2126 + c.greenComponent * 0.7152 + c.blueComponent * 0.0722) * 255)) }
        } }
        all.sort()
        return all.isEmpty ? nil : all[all.count / 2]
    }

    /// A click elsewhere closes the island, so try again before giving up.
    @MainActor func look(key: Bool) -> Int? {
        for _ in 0..<4 {
            back.orderFrontRegardless(); panel.orderFrontRegardless()
            island.open(.help)
            if key { panel.makeKey() } else { panel.yieldKeyboard() }
            wait(0.8)
            let b = brightness()
            if model.mode == .expanded, panel.isKeyWindow == key { return b }
        }
        return nil
    }

    wait(0.5)
    for (name, colour) in [("black", NSColor.black), ("grey", NSColor.gray), ("white", NSColor.white)] {
        back.backgroundColor = colour
        guard let idle = look(key: false), let key = look(key: true) else { check(false, "over \(name): the island was closed or lost the keyboard, run again"); continue }
        check(abs(idle - key) <= 10, "over \(name): same glass with and without the keyboard (\(idle), \(key))")
    }

    // Drop is left out: opening it starts looking for nearby devices.
    let tabs: [IslandTab] = [.today, .focus, .shelf, .recent, .media]
    _ = look(key: true)
    for tab in tabs { model.select(tab); wait(0.4) }   // the first visit loads fonts and symbols
    let hitches = Hitches()
    let link = panel.contentView!.displayLink(target: hitches, selector: #selector(Hitches.tick))
    link.add(to: .main, forMode: .common)
    var worst: [Double] = []
    for _ in 0..<4 { for tab in tabs {
        hitches.last = 0; hitches.worst = 0
        model.select(tab); wait(0.4)
        worst.append(hitches.worst)
    } }
    link.invalidate(); worst.sort()
    // The median, so that one busy moment on the Mac doesn't fail the run.
    let typical = worst[worst.count / 2], limit = onVirtualMachine() ? 100.0 : 50.0
    check(typical <= limit, String(format: "tabs switch smoothly (typical longest pause %.0f ms, worst %.0f ms, limit %.0f ms)", typical, worst.last!, limit))

    if look(key: true) == nil { check(false, "Esc: the island lost the keyboard, run again") } else {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            NSApp.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                             context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        }
        wait(0.4)
        check(model.mode == .compact, "Esc closes the island")
    }

    print(failures == 0 ? "Glass: all passed" : "Glass: \(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
