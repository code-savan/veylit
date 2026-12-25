// AI: how much Claude Code and Codex have been used, and what they're working on now.
//
// Plan limits come from the tools themselves (see AILimits.swift). The rest is in the logs both keep on this Mac:
//   ~/.claude/projects/**/*.jsonl   one line per reply, with its token counts
//   ~/.claude/sessions/*.json       every open session and whether it's busy
//   ~/.codex/sessions/**/*.jsonl    token counts, when a task starts and ends
//   ~/.codex/session_index.jsonl    the names of Codex tasks
// The logs are only read, and sign-in files are never opened. Chats on claude.ai or chatgpt.com, and
// tasks running in the cloud, leave nothing here, so the tokens and tasks don't include them.

import AppKit
import SwiftUI
import Observation

enum AITool: String, CaseIterable, Identifiable {
    case claude, codex
    var id: String { rawValue }
    var title: String { self == .claude ? "Claude Code" : "Codex" }
    var symbol: String { self == .claude ? "asterisk" : "terminal.fill" }
    var tint: Color { self == .claude ? Color(red: 0.93, green: 0.56, blue: 0.42) : Color(red: 0.52, green: 0.7, blue: 1) }
    fileprivate var bundleIDs: [String] { self == .claude ? ["com.anthropic.claudefordesktop"] : ["com.openai.codex", "com.openai.chat"] }
    var app: URL? { bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first }
}

struct AITask: Equatable, Identifiable {
    var id: String
    var tool: AITool
    var title: String
    var project: String
    var since: Date
    /// Stopped to ask you something.
    var waiting = false
    /// Opens this very chat in the tool's app.
    var link: URL?
    /// The program doing the work, for one started in a terminal.
    var pid: Int32?

    /// Shows the chat: in its own app, or by bringing forward the terminal it runs in.
    @MainActor func open() {
        if let link, let app = tool.app {
            NSWorkspace.shared.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else if let pid, let owner = Self.owner(of: pid) {
            owner.activate()
        } else if let app = tool.app {
            NSWorkspace.shared.open(app)
        }
    }

    /// The app a program was started from, found by going up through its parents.
    static func owner(of pid: Int32) -> NSRunningApplication? {
        var pid = pid
        for _ in 0..<12 where pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular { return app }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            pid = Int32(info.pbi_ppid)
        }
        return nil
    }

    /// The IDs come from files, so only ones that look like IDs become links.
    static func link(_ tool: AITool, id: String?) -> URL? {
        guard let id, id.count <= 70, id.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "-" || $0 == "_") }) else { return nil }
        if tool == .claude { return id.hasPrefix("local_") ? URL(string: "claude://code/continue?session=\(id)") : nil }
        return UUID(uuidString: id) == nil ? nil : URL(string: "codex://threads/\(id)")
    }
}

struct AIUse: Equatable {
    /// Tokens for each of the last seven days, today last. Re-read context is kept apart: it's
    /// most of the traffic, costs a fraction as much, and would drown out the rest.
    var days = [Int](repeating: 0, count: 7)
    var rereadToday = 0
    var today: Int { days.last ?? 0 }
    var week: Int { days.reduce(0, +) }
}

struct AISnapshot: Equatable {
    /// Only the tools that have been used on this Mac.
    var use: [AITool: AIUse] = [:]
    var tasks: [AITask] = []
}

// MARK: - Reading

/// Reads the logs away from the main thread. It remembers how far it got in each file, so after
/// the first look it only reads what's new.
actor AIReader {
    private struct Entry { var tool: AITool; var date: Date; var fresh: Int; var reread: Int }
    private struct Log {
        var offset = 0
        var id = "", cwd = "", helper = false
        var started: Date?
        var total: [Int] = []
    }
    private let home: URL
    private var logs: [String: Log] = [:]
    private var entries: [String: Entry] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    func read(now: Date = Date()) -> AISnapshot {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        let starts = (0..<7).map { cal.date(byAdding: .day, value: $0 - 6, to: today) ?? today }
        var out = AISnapshot()

        let claude = home.appendingPathComponent(".claude"), codex = home.appendingPathComponent(".codex")
        for (tool, folder) in [(AITool.claude, claude.appendingPathComponent("projects")), (.codex, codex.appendingPathComponent("sessions"))]
        where FileManager.default.fileExists(atPath: folder.path) {
            out.use[tool] = AIUse()
            for file in Self.files(in: folder, since: starts[0]) { catchUp(file.url, size: file.size, tool: tool) }
        }

        entries = entries.filter { $0.value.date >= starts[0] }
        for e in entries.values {
            guard let day = starts.lastIndex(where: { $0 <= e.date }) else { continue }
            out.use[e.tool]?.days[day] += e.fresh
            if day == 6 { out.use[e.tool]?.rereadToday += e.reread }
        }

        out.tasks = (claudeTasks(claude.appendingPathComponent("sessions")) + codexTasks(codex, now: now))
            .sorted { ($0.waiting ? 0 : 1, $1.since) < ($1.waiting ? 0 : 1, $0.since) }
        return out
    }

    private static func files(in folder: URL, since: Date) -> [(url: URL, size: Int)] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return [] }
        return all.compactMap { item in
            guard let url = item as? URL, url.pathExtension == "jsonl", let v = try? url.resourceValues(forKeys: keys),
                  let date = v.contentModificationDate, date >= since else { return nil }
            return (url, v.fileSize ?? 0)
        }
    }

    /// Takes in whatever was added to a log since last time. A half-written last line waits for the next look.
    private func catchUp(_ url: URL, size: Int, tool: AITool) {
        var log = logs[url.path] ?? Log()
        if size < log.offset { log = Log() }
        defer { logs[url.path] = log }
        guard size > log.offset, let file = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: UInt64(log.offset))) != nil else { return }
        var rest = Data()
        while true {
            let more = autoreleasepool { () -> Bool in
                guard let chunk = try? file.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
                rest.append(chunk)
                let used = Self.lines(rest) { line in
                    if tool == .claude { claudeLine(line) } else { codexLine(line, &log) }
                }
                log.offset += used
                rest = Data(rest.dropFirst(used))
                return true
            }
            if !more { return }
        }
    }

    /// Calls `body` with each whole line and returns how many bytes they took.
    private static func lines(_ data: Data, _ body: (UnsafeRawBufferPointer) -> Void) -> Int {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return 0 }
            var at = 0
            while at < raw.count, let end = memchr(base + at, 10, raw.count - at) {
                let length = UnsafeRawPointer(end) - (base + at)
                body(UnsafeRawBufferPointer(start: base + at, count: length))
                at += length + 1
            }
            return at
        }
    }

    private static func has(_ line: UnsafeRawBufferPointer, _ text: StaticString, within: Int = .max) -> Bool {
        guard let base = line.baseAddress else { return false }
        return memmem(base, min(line.count, within), text.utf8Start, text.utf8CodeUnitCount) != nil
    }

    private static func json(_ line: UnsafeRawBufferPointer) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
    }

    private static let stamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static func date(_ value: Any?) -> Date? { (value as? String).flatMap { try? stamp.parse($0) } }
    private static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }

    /// One reply is logged once for each part of it, and copied into sessions that branch off, so it's counted by its ID.
    private func claudeLine(_ line: UnsafeRawBufferPointer) {
        guard Self.has(line, "\"usage\":{"), let o = Self.json(line), o["type"] as? String == "assistant",
              let date = Self.date(o["timestamp"]), let message = o["message"] as? [String: Any],
              let id = message["id"] as? String, let u = message["usage"] as? [String: Any] else { return }
        let fresh = Self.int(u["input_tokens"]) + Self.int(u["cache_creation_input_tokens"]) + Self.int(u["output_tokens"])
        let old = entries[id]
        entries[id] = Entry(tool: .claude, date: old?.date ?? date, fresh: max(old?.fresh ?? 0, fresh),
                            reread: max(old?.reread ?? 0, Self.int(u["cache_read_input_tokens"])))
    }

    private func codexLine(_ line: UnsafeRawBufferPointer, _ log: inout Log) {
        // The kind of line is always near the front, so the long ones needn't be searched.
        let front = 260
        guard Self.has(line, "\"token_count\"", within: front) || Self.has(line, "\"task_started\"", within: front)
                || Self.has(line, "\"task_complete\"", within: front) || Self.has(line, "\"turn_aborted\"", within: front)
                || Self.has(line, "\"session_meta\"", within: front),
              let o = Self.json(line), let p = o["payload"] as? [String: Any], let date = Self.date(o["timestamp"]) else { return }
        if o["type"] as? String == "session_meta" {
            // A branched-off session repeats its parent's; the first is its own.
            guard log.id.isEmpty else { return }
            log.id = p["id"] as? String ?? ""; log.cwd = p["cwd"] as? String ?? ""
            log.helper = !(p["source"] is String)
            return
        }
        switch p["type"] as? String {
        case "task_started": log.started = date
        case "task_complete", "turn_aborted": log.started = nil
        case "token_count":
            guard let info = p["info"] as? [String: Any], let all = info["total_token_usage"] as? [String: Any],
                  let last = info["last_token_usage"] as? [String: Any] else { return }
            // The same count is sometimes logged twice; the running total gives that away.
            let total = ["input_tokens", "cached_input_tokens", "output_tokens"].map { Self.int(all[$0]) }
            guard total != log.total else { return }
            log.total = total
            let cached = Self.int(last["cached_input_tokens"])
            entries["\(date.timeIntervalSince1970)/\(total)"] =
                Entry(tool: .codex, date: date, fresh: max(0, Self.int(last["input_tokens"]) - cached) + Self.int(last["output_tokens"]), reread: cached)
        default: break
        }
    }

    // MARK: running now

    private func claudeTasks(_ folder: URL) -> [AITask] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in
            guard url.pathExtension == "json", let data = try? Data(contentsOf: url),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let status = o["status"] as? String, status == "busy" || status == "waiting",
                  let pid = (o["pid"] as? NSNumber)?.int32Value, pid > 0, kill(pid, 0) == 0 || errno == EPERM   // a crash leaves its file behind
            else { return nil }
            let project = ((o["cwd"] as? String ?? "") as NSString).lastPathComponent
            let ms = (o[status == "waiting" ? "statusUpdatedAt" : "promptedAt"] ?? o["statusUpdatedAt"] ?? o["startedAt"]) as? NSNumber
            return AITask(id: "claude/" + (o["sessionId"] as? String ?? "\(pid)"), tool: .claude,
                          title: Self.name(o["name"] as? String, or: project), project: project,
                          since: ms.map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } ?? Date(), waiting: status == "waiting",
                          link: AITask.link(.claude, id: o["hostSessionId"] as? String), pid: pid)
        }
    }

    /// Codex doesn't say "I'm still here", so a task whose log has been silent this long counts as gone.
    static let silence: TimeInterval = 30 * 60

    private func codexTasks(_ folder: URL, now: Date) -> [AITask] {
        let running = logs.filter { path, log in
            guard log.started != nil, !log.helper, path.contains("/.codex/") else { return false }
            let touched = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
            return touched.map { now.timeIntervalSince($0) < Self.silence } ?? false
        }
        guard !running.isEmpty else { return [] }
        var names: [String: String] = [:]   // renamed tasks appear again, further down
        if let index = try? Data(contentsOf: folder.appendingPathComponent("session_index.jsonl")) {
            _ = Self.lines(index) { line in
                if let o = Self.json(line), let id = o["id"] as? String { names[id] = o["thread_name"] as? String }
            }
        }
        return running.map { path, log in
            let project = (log.cwd as NSString).lastPathComponent
            return AITask(id: "codex/" + path, tool: .codex, title: Self.name(names[log.id], or: project), project: project, since: log.started ?? now,
                          link: AITask.link(.codex, id: log.id))
        }
    }

    private static func name(_ name: String?, or project: String) -> String {
        let clean = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? (project.isEmpty ? "Untitled task" : project) : clean
    }
}

// MARK: - Model

@MainActor @Observable
final class AIModel {
    static let shared = AIModel()
    private(set) var snapshot = AISnapshot()
    private(set) var ready = false
    /// What each tool last said. Missing until it has answered; empty if it couldn't.
    private(set) var limits: [AITool: [AILimit]] = [:]
    @ObservationIgnored private var asked: Date?
    @ObservationIgnored private var reader = AIReader()
    @ObservationIgnored private var looking = false

    var tools: [AITool] { AITool.allCases.filter { snapshot.use[$0] != nil } }
    var tasks: [AITask] { snapshot.tasks }

    static let shownTasks = 3
    static let useHeight: CGFloat = 96, rowHeight: CGFloat = 32

    var cardHeight: CGFloat {
        guard ready, !tools.isEmpty else { return 72 }
        let rows = min(Self.shownTasks, max(1, tasks.count)) + (tasks.count > Self.shownTasks ? 1 : 0)
        return Self.useHeight + Space.s + CGFloat(rows) * Self.rowHeight + 10
    }

    /// One look at the logs. Nothing runs in between: the island asks when it opens, and the card while it shows.
    func look() async {
        guard P.aiTab, !looking else { return }
        looking = true
        defer { looking = false }
        let new = await reader.read()
        show(new)
    }

    func follow() async {
        while !Task.isCancelled {
            await look()
            askLimits()
            try? await Task.sleep(for: .seconds(4))
        }
    }

    /// Asks each tool for its limits, at most every two minutes and only while the card shows.
    private func askLimits() {
        guard P.aiTab, asked.map({ Date().timeIntervalSince($0) > 120 }) ?? true else { return }
        asked = Date()
        for tool in tools {
            Task {
                let new = await AILimits.ask(tool)
                // One missed answer isn't news: keep what it said before.
                let value = new.flatMap { $0.isEmpty ? nil : $0 } ?? limits[tool] ?? []
                guard value != limits[tool] else { return }
                withAnimation(Motion.pick(Motion.smooth)) { limits[tool] = value }
            }
        }
    }

    private func show(_ new: AISnapshot) {
        guard !ready || new != snapshot else { return }
        withAnimation(Motion.pick(Motion.morph)) { snapshot = new; ready = true }
    }

    nonisolated static func short(_ n: Int) -> String {
        func one(_ v: Double, _ unit: String) -> String { (v < 99.95 ? String(format: "%.1f", v) : String(format: "%.0f", v)).replacingOccurrences(of: ".0", with: "") + unit }
        switch n {
        case ..<1000: return "\(max(0, n))"
        case ..<999_500: return one(Double(n) / 1000, "K")
        case ..<999_500_000: return one(Double(n) / 1_000_000, "M")
        default: return one(Double(n) / 1_000_000_000, "B")
        }
    }

    nonisolated static func elapsed(_ since: Date, now: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(since)) / 60)
        if minutes < 1 { return "just now" }
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

// MARK: - Card

struct AICard: View {
    var body: some View {
        let ai = AIModel.shared
        Group {
            if !ai.ready {
                EmptyCard(symbol: "sparkles", title: "Adding it up", detail: "Reading the Claude Code and Codex logs on this Mac.")
            } else if ai.tools.isEmpty {
                EmptyCard(symbol: "sparkles", title: "No AI tools yet", detail: "Use Claude Code or Codex on this Mac and it shows up here.")
            } else {
                VStack(spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        ForEach(ai.tools) { tool in UseWell(tool: tool, use: ai.snapshot.use[tool] ?? AIUse(), limits: ai.limits[tool]) }
                    }
                    .frame(height: AIModel.useHeight)
                    RunningWell(tasks: ai.tasks)
                }
            }
        }
        .task { await ai.follow() }
    }
}

private struct UseWell: View {
    let tool: AITool
    let use: AIUse
    let limits: [AILimit]?
    var body: some View {
        Button { if let app = tool.app { NSWorkspace.shared.open(app) } } label: {
            Well {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: tool.symbol).font(.system(size: 10.5, weight: .bold)).foregroundStyle(tool.tint)
                        Text(tool.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(tool.tint).lineLimit(1)
                        Spacer(minLength: 4)
                        WeekBars(days: use.days, tint: tool.tint)
                    }
                    .frame(height: 16)
                    Spacer(minLength: 0)
                    if let limits, !limits.isEmpty {
                        TimelineView(.periodic(from: .now, by: 30)) { ctx in
                            VStack(spacing: 4) { ForEach(limits.prefix(2)) { LimitRow(limit: $0, tint: tool.tint, now: ctx.date) } }
                        }
                    } else {
                        Text(limits == nil ? "Checking your limits…" : "Couldn't check your limits").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text(tokens).font(.system(size: 11)).monospacedDigit().foregroundStyle(Ink.tertiary).lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(PressScaleStyle())
        .help("Today: \(AIModel.short(use.today)) new tokens, plus \(AIModel.short(use.rereadToday)) of context read again. Counted from the logs on this Mac.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tool.title): " + ((limits ?? []).map { "\($0.name) limit \($0.percent) percent used" } + [tokens]).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
    private var tokens: String { "\(AIModel.short(use.today)) tokens today · \(AIModel.short(use.week)) in 7 days" }
}

/// How much of one allowance is used, and when it starts again.
private struct LimitRow: View {
    let limit: AILimit
    let tint: Color
    let now: Date
    var body: some View {
        // A window that has started again since we asked is empty, whatever the last answer was.
        let percent = limit.resets.map { $0 <= now } == true ? 0 : limit.percent
        let color = percent >= 80 ? Ink.alarm : tint
        HStack(spacing: 6) {
            Text(limit.name).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.secondary).frame(width: 42, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(color).frame(width: percent == 0 ? 0 : max(4, geo.size.width * CGFloat(percent) / 100))
                }
            }
            .frame(height: 4)
            Text("\(percent)%").font(.system(size: 12, weight: .semibold)).foregroundStyle(percent >= 80 ? Ink.alarm : Ink.primary).fixedSize().frame(width: 38, alignment: .trailing)
            Text(limit.resetsIn(now: now)).font(.system(size: 11)).foregroundStyle(Ink.tertiary).frame(width: 44, alignment: .trailing)
                .help("Until this limit starts again")
        }
        .monospacedDigit().lineLimit(1).frame(height: 15)
    }
}

/// Tokens on each of the last seven days, today brightest.
private struct WeekBars: View {
    let days: [Int]
    let tint: Color
    var body: some View {
        let top = max(1, days.max() ?? 1)
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, n in
                Capsule().fill(n == 0 ? Ink.fillHover : tint.opacity(i == days.count - 1 ? 1 : 0.5))
                    .frame(width: 4, height: max(4, 14 * CGFloat(n) / CGFloat(top)))
            }
        }
        .frame(height: 14, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

private struct RunningWell: View {
    let tasks: [AITask]
    var body: some View {
        let more = tasks.count - AIModel.shownTasks
        Well(vertical: 5) {
            VStack(alignment: .leading, spacing: 0) {
                if tasks.isEmpty {
                    HStack(spacing: Space.s) {
                        Image(systemName: "moon.zzz.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.tertiary).frame(width: 16)
                        Text("Nothing running right now").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.secondary)
                    }
                    .frame(height: AIModel.rowHeight)
                }
                ForEach(tasks.prefix(AIModel.shownTasks)) { TaskRow(task: $0).frame(height: AIModel.rowHeight) }
                if more > 0 {
                    Text("and \(more) more").font(.system(size: 11)).foregroundStyle(Ink.tertiary).padding(.leading, 24).frame(height: AIModel.rowHeight)
                }
            }
        }
    }
}

private struct TaskRow: View {
    let task: AITask
    @State private var hover = false
    var body: some View {
        Button { task.open() } label: {
            HStack(spacing: Space.s) {
                Image(systemName: task.tool.symbol).font(.system(size: 10.5, weight: .bold)).foregroundStyle(task.tool.tint).frame(width: 16)
                Text(task.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                if task.project != task.title, !task.project.isEmpty {
                    Text(task.project).font(.system(size: 11)).foregroundStyle(Ink.tertiary).lineLimit(1).layoutPriority(-1)
                }
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 20)) { ctx in
                    Text(task.waiting ? "Needs you" : AIModel.elapsed(task.since, now: ctx.date))
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(task.waiting ? Ink.alarm : Ink.secondary).fixedSize()
                }
                // The dot turns into an arrow under the pointer, so it's clear the row goes somewhere.
                ZStack {
                    if hover { Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.primary) }
                    else { Circle().fill(task.waiting ? Ink.alarm : Ink.focus).frame(width: 6, height: 6) }
                }
                .frame(width: 12)
            }
            .padding(.horizontal, 6).frame(height: AIModel.rowHeight - 4)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hover ? Ink.fillHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .padding(.horizontal, -6)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: hover)
        .help("Open this chat")
        .accessibilityLabel("\(task.tool.title), \(task.title), \(task.waiting ? "needs you" : "working")")
        .accessibilityHint("Opens this chat")
    }
}
