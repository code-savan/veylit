// Plan limits for the AI tab: how much of the 5-hour and weekly allowance is used.
//
// Veylit has no access to either account. It starts the tool you already have, `claude` or `codex`,
// asks it one question and closes it again. The tool checks with its own service, signed in as it
// always is. No prompt is sent, so asking uses none of the allowance.

import Foundation

struct AILimit: Equatable, Identifiable {
    var percent: Int
    var minutes: Int
    /// Nothing while a window hasn't started.
    var resets: Date?
    var id: Int { minutes }
    var name: String {
        switch minutes {
        case 10080: return "Weekly"
        case 1440...: return "\(minutes / 1440)-day"
        default: return "\(max(1, minutes / 60))-hour"
        }
    }
    func resetsIn(now: Date) -> String {
        guard let resets, resets > now else { return "" }
        let m = Int(ceil(resets.timeIntervalSince(now) / 60))
        if m >= 1440 { return "\(m / 1440)d \(m % 1440 / 60)h" }
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}

enum AILimits {
    /// The limits a tool reports, shortest first. Nothing if it isn't installed, signed in or online.
    static func ask(_ tool: AITool) async -> [AILimit]? {
        guard let program = programs(tool).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                done.resume(returning: run(program, arguments(tool), saying: questions(tool)) { parse($0, from: tool) })
            }
        }
    }

    private static func programs(_ tool: AITool) -> [String] {
        let name = tool.rawValue, home = NSHomeDirectory()
        let usual = ["\(home)/.local/bin/\(name)", "/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)"]
        return usual + (tool == .claude ? ["\(home)/.claude/local/claude"]
            : ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex", "/Applications/Codex.app/Contents/Resources/codex"])
    }

    /// Claude Code starts without your plugins, hooks or servers, and leaves no session behind.
    private static func arguments(_ tool: AITool) -> [String] {
        tool == .codex ? ["app-server"]
            : ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
               "--no-session-persistence", "--strict-mcp-config", "--setting-sources", ""]
    }

    private static func questions(_ tool: AITool) -> String {
        tool == .claude ? #"{"type":"control_request","request_id":"veylit","request":{"subtype":"get_usage"}}"# + "\n"
            : #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"veylit","title":"Veylit","version":"1"}}}"# + "\n"
            + #"{"method":"initialized"}"# + "\n" + #"{"id":2,"method":"account/rateLimits/read"}"# + "\n"
    }

    /// One line of an answer. Nothing if it's about something else; empty if the tool has no limits to tell.
    static func parse(_ line: Data, from tool: AITool) -> [AILimit]? {
        guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return nil }
        var found: [AILimit] = []
        if tool == .claude {
            guard o["type"] as? String == "control_response", let outer = o["response"] as? [String: Any] else { return nil }
            let limits = (outer["response"] as? [String: Any])?["rate_limits"] as? [String: Any]
            for (key, minutes) in [("five_hour", 300), ("seven_day", 10080)] {
                guard let w = limits?[key] as? [String: Any], let used = w["utilization"] as? NSNumber else { continue }
                found.append(AILimit(percent: whole(used), minutes: minutes, resets: (w["resets_at"] as? String).flatMap(date)))
            }
        } else {
            guard (o["id"] as? NSNumber)?.intValue == 2 else { return nil }
            let limits = (o["result"] as? [String: Any])?["rateLimits"] as? [String: Any]
            for key in ["primary", "secondary"] {
                guard let w = limits?[key] as? [String: Any], let used = w["usedPercent"] as? NSNumber,
                      let minutes = (w["windowDurationMins"] as? NSNumber)?.intValue else { continue }
                found.append(AILimit(percent: whole(used), minutes: minutes, resets: (w["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }))
            }
        }
        return found.sorted { $0.minutes < $1.minutes }
    }

    private static func whole(_ n: NSNumber) -> Int { min(100, max(0, Int(n.doubleValue.rounded()))) }
    private static func date(_ s: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(s)) ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(s))
    }

    /// Starts a program, says something to it and returns the first line that answers. Always ends it, after 20 seconds at most.
    static func run<T>(_ program: String, _ arguments: [String], saying words: String, within seconds: Double = 20, answer: (Data) -> T?) -> T? {
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = URL(fileURLWithPath: program)
        p.arguments = arguments
        p.currentDirectoryURL = FileManager.default.temporaryDirectory   // not in anybody's project
        // Apps start with a bare PATH, and some installs are scripts that need to find node.
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\((program as NSString).deletingLastPathComponent):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        p.environment = env
        p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)   // if it quits early, that's no reason for Veylit to
        do { try p.run() } catch { return nil }
        let deadline = DispatchWorkItem { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds, execute: deadline)
        defer {
            try? input.fileHandleForWriting.close()
            if p.isRunning { p.terminate() }
            p.waitUntilExit()   // the deadline still stands, in case it ignores being asked
            deadline.cancel()
        }
        try? input.fileHandleForWriting.write(contentsOf: Data(words.utf8))
        var buffer = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else { return nil }
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[buffer.index(after: end)...])
                if let found = answer(line) { return found }
            }
        }
    }
}
