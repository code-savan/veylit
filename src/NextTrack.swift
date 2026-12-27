import SwiftUI

/// The song after this one in Music. Music's scripting gives the playlist's listed order, not its
/// queue, so this stays empty with shuffle or repeat-one on. Songs added with Play Next aren't seen.
@MainActor @Observable
final class NextTrack {
    static let shared = NextTrack()
    private(set) var line: String?
    private(set) var after = ""

    nonisolated static let script = """
    if application id "com.apple.Music" is not running then return ""
    tell application id "com.apple.Music"
        if shuffle enabled or song repeat is one then return ""
        set i to index of current track
        set p to current playlist
        set now to name of current track
        if name of track i of p is not now then return ""
        if i < (count of tracks of p) then
            set n to track (i + 1) of p
        else if song repeat is all then
            set n to track 1 of p
        else
            return ""
        end if
        return now & linefeed & name of n & linefeed & artist of n
    end tell
    """

    /// Asks again every few seconds while the card is open, so turning shuffle on clears the line.
    func watch(_ title: String, in bundleID: String) async {
        guard bundleID == "com.apple.Music" else { line = nil; return }
        while !Task.isCancelled {
            let out = await Task.detached { Self.ask() }.value
            if Task.isCancelled { return }
            let parts = out.components(separatedBy: "\n")
            after = title
            line = parts.count == 3 && parts[0] == title ? [parts[1], parts[2]].filter { !$0.isEmpty }.joined(separator: " · ") : nil
            try? await Task.sleep(for: .seconds(3))
        }
    }

    nonisolated private static func ask() -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}
