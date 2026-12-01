import AppKit
import Foundation
let app = NSApplication.shared
typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
typealias RegisterFn = @convention(c) (DispatchQueue) -> Void
let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)!
let f = unsafeBitCast(dlsym(h, "MRMediaRemoteGetNowPlayingInfo"), to: GetInfoFn.self)
let reg = unsafeBitCast(dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications"), to: RegisterFn.self)

func cfkey(_ h: UnsafeMutableRawPointer, _ symbol: String) -> String {
    guard let p = dlsym(h, symbol) else { return "" }
    return p.assumingMemoryBound(to: CFString.self).pointee as String? ?? ""
}
for n in ["kMRMediaRemoteNowPlayingInfoDidChangeNotification", "kMRMediaRemoteNowPlayingApplicationDidChangeNotification"] {
    print("key \(n) = '\(cfkey(h, n))'")
}
print("infoTitle key = '" + cfkey(h, "kMRMediaRemoteNowPlayingInfoTitle") + "'")
reg(DispatchQueue.global(qos: .utility))
for n in ["kMRMediaRemoteNowPlayingInfoDidChangeNotification", "kMRMediaRemoteNowPlayingApplicationDidChangeNotification"] {
    let name = cfkey(h, n)
    NotificationCenter.default.addObserver(forName: NSNotification.Name(rawValue: name), object: nil, queue: .main) { _ in
        print("NOTIFICATION arrived:", name)
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    f(DispatchQueue.global(qos: .utility)) { dict in
        print("after-full-seq nil?:", dict == nil, (dict as NSDictionary?)?.count ?? -1)
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { exit(0) }
app.run()
