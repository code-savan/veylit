// The charging light over the lock screen: its window can be lifted above the
// lock screen, the screen's frame clock keeps running for it, and nothing is
// left behind. Shows one tiny clear window for about a second; doesn't lock the Mac.
import AppKit

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok   \(what)" : "  FAIL \(what)"); if !ok { failures += 1 } }

final class Counter: NSObject { var n = 0; @objc func tick(_ l: CADisplayLink) { n += 1 } }

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    guard let screen = NSScreen.screens.first else { print("  skip (no display)"); exit(0) }
    check(LivingLight.lock !== LivingLight.shared, "has its own window, apart from the wake cover")
    let p = NSPanel(contentRect: CGRect(x: 20, y: 20, width: 4, height: 4), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false; p.backgroundColor = .clear; p.ignoresMouseEvents = true; p.canBecomeVisibleWithoutLogin = true
    check(LivingLight.lock.raise(p), "macOS moves the window above the lock screen")
    let c = Counter()
    let link = screen.displayLink(target: c, selector: #selector(Counter.tick(_:)))
    link.add(to: .main, forMode: .common)
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    link.invalidate()
    check(c.n > 20, "frames keep coming (\(c.n) in a second)")
    p.orderOut(nil)
    LivingLight.lock.finish()
    check(LivingLight.lock.isIdle, "nothing is left behind")
    check(LivingLight.lock.blackout(on: screen) && LivingLight.lock.dim && !LivingLight.lock.isIdle, "black goes up when the screen was off")
    LivingLight.lock.finish()
    check(LivingLight.lock.isIdle && !LivingLight.lock.dim, "and always comes away")
    check(LivingLight.touched(since: .distantPast) && !LivingLight.touched(since: Date().addingTimeInterval(5)), "knows whether someone touched the Mac")
}
print(failures == 0 ? "Lock light: all passed" : "Lock light: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
