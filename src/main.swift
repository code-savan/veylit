// Veylit — a Dynamic Island for your Mac.
// AppKit + SwiftUI, built with swiftc (see scripts/build.sh). No Xcode project needed.

import AppKit

let application = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
application.delegate = delegate
application.run()
