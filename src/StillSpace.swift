// Keeps the island still while desktops slide past.
//
// macOS 27.2 carries `.stationary` windows along with the desktop. A window in a SkyLight space of
// its own belongs to no desktop, so it stays where it is, under the camera. Same private calls as
// the lock screen card. If they fail, `init` or `hold` says so and the island behaves as before.

import AppKit

@MainActor
final class StillSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Level = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Void
    private typealias Move = @convention(c) (Int32, Int32, CFArray, Int32) -> Void
    private typealias Where = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private let connection: Int32
    private let space: Int32
    private let show: Show
    private let move: Move
    private let spacesOf: Where

    init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW | RTLD_LOCAL),
              let c = dlsym(h, "SLSMainConnectionID"), let s = dlsym(h, "SLSSpaceCreate"), let l = dlsym(h, "SLSSpaceSetAbsoluteLevel"),
              let sh = dlsym(h, "SLSShowSpaces"), let m = dlsym(h, "SLSSpaceAddWindowsAndRemoveFromSpaces"), let w = dlsym(h, "SLSCopySpacesForWindows") else { return nil }
        connection = unsafeBitCast(c, to: Connection.self)()
        space = unsafeBitCast(s, to: Create.self)(connection, 1, 0)
        show = unsafeBitCast(sh, to: Show.self)
        move = unsafeBitCast(m, to: Move.self)
        spacesOf = unsafeBitCast(w, to: Where.self)
        // Level 0, like the desktops, so menus and dragged files still go over the island.
        guard space > 0, unsafeBitCast(l, to: Level.self)(connection, space, 0) == 0 else { return nil }
    }

    /// In no ordinary desktop, so in the still one.
    func holds(_ window: NSWindow) -> Bool {
        (spacesOf(connection, 7, [window.windowNumber] as CFArray)?.takeRetainedValue() as? [Int] ?? []).isEmpty
    }

    /// Call it with the window on screen: ordering a window out takes it out of its space.
    @discardableResult
    func hold(_ window: NSWindow) -> Bool {
        guard window.isVisible else { return false }
        if holds(window) { return true }
        show(connection, [space] as CFArray)
        move(connection, space, [window.windowNumber] as CFArray, 7)
        return holds(window)
    }
}
