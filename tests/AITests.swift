// AI tab: what the Claude Code and Codex logs add up to, and which tasks count as running.
// Works on made-up logs in a temporary folder; never looks at yours.

import Foundation

var failures = 0
@MainActor func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }

let fm = FileManager.default
let home = fm.temporaryDirectory.appendingPathComponent("veylit-ai-tests-\(getpid())")
let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
let stamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
func at(_ ago: TimeInterval) -> String { now.addingTimeInterval(-ago).formatted(stamp) }
let day: TimeInterval = 86400

@MainActor func write(_ path: String, _ lines: [String], ending: String = "\n") {
    let url = home.appendingPathComponent(path)
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data((lines.joined(separator: "\n") + ending).utf8).write(to: url)
}
@MainActor func append(_ path: String, _ text: String) {
    let f = try! FileHandle(forWritingTo: home.appendingPathComponent(path)); f.seekToEndOfFile(); f.write(Data(text.utf8)); try! f.close()
}
func reply(_ id: String, _ ago: TimeInterval, _ input: Int, _ write: Int, _ read: Int, _ output: Int) -> String {
    #"{"parentUuid":"x","message":{"id":"\#(id)","role":"assistant","usage":{"input_tokens":\#(input),"cache_creation_input_tokens":\#(write),"cache_read_input_tokens":\#(read),"output_tokens":\#(output)}},"type":"assistant","timestamp":"\#(at(ago))"}"#
}
func event(_ ago: TimeInterval, _ payload: String) -> String { #"{"timestamp":"\#(at(ago))","ordinal":1,"type":"event_msg","payload":{"type":\#(payload)}}"# }
func count(_ ago: TimeInterval, total: (Int, Int, Int), last: (Int, Int, Int)) -> String {
    func u(_ t: (Int, Int, Int)) -> String { #"{"input_tokens":\#(t.0),"cached_input_tokens":\#(t.1),"output_tokens":\#(t.2)}"# }
    return event(ago, #""token_count","info":{"total_token_usage":\#(u(total)),"last_token_usage":\#(u(last))}"#)
}
func meta(_ id: String, source: String = #""vscode""#) -> String { #"{"timestamp":"\#(at(500))","type":"session_meta","payload":{"id":"\#(id)","cwd":"/work/shop","source":\#(source)}}"# }

let empty = await AIReader(home: home).read(now: now)
check(empty == AISnapshot(), "a Mac without either tool shows neither")

print("Claude Code")
let chat = ".claude/projects/p/a.jsonl"
write(chat, [
    reply("m1", 60, 2, 100, 9000, 10), reply("m1", 59, 2, 100, 9000, 50),          // one reply, logged twice as it grew
    reply("m2", 2 * day, 1, 0, 0, 9), reply("m3", 9 * day, 1, 0, 0, 5000),          // two days ago; too long ago
    #"{"type":"user","message":{"content":"say \"usage\":{ please"},"timestamp":"\#(at(5))"}"#, "not json",
])
write(".claude/projects/p/a/subagents/b.jsonl", [reply("m1", 60, 2, 100, 9000, 50), reply("m4", 30, 0, 0, 0, 7)])
let reader = AIReader(home: home)
var s = await reader.read(now: now)
check(s.use[.claude]?.today == 159, "counts each reply once, at its final size, helpers included (\(s.use[.claude]?.today ?? -1))")
check(s.use[.claude]?.rereadToday == 9000, "keeps context read again apart")
check(s.use[.claude]?.days == [0, 0, 0, 0, 10, 0, 159] && s.use[.claude]?.week == 169, "puts each on its day and stops at seven")
check(s.use[.codex] == nil, "leaves out a tool that isn't here")
let next = reply("m5", 10, 0, 0, 0, 1000)
append(chat, String(next.prefix(40)))
s = await reader.read(now: now)
check(s.use[.claude]?.today == 159, "waits for a line that's still being written")
append(chat, String(next.dropFirst(40)) + "\n")
s = await reader.read(now: now)
check(s.use[.claude]?.today == 1159, "then adds it, without counting the rest again")

print("Codex")
let rollout = ".codex/sessions/2026/01/01/rollout-1.jsonl"
write(rollout, [
    meta("t1"), meta("parent"), event(400, #""task_started""#),
    count(300, total: (1000, 800, 20), last: (1000, 800, 20)), count(299, total: (1000, 800, 20), last: (1000, 800, 20)),
    count(200, total: (3000, 2500, 50), last: (2000, 1700, 30)),
])
write(".codex/session_index.jsonl", [#"{"id":"t1","thread_name":"Old name"}"#, #"{"id":"t1","thread_name":"Fix checkout"}"#])
s = await reader.read(now: now)
check(s.use[.codex]?.today == 550 && s.use[.codex]?.rereadToday == 2500, "adds up each step once (\(s.use[.codex]?.today ?? -1))")

print("Limits")
let claudeSays = #"{"type":"control_response","response":{"subtype":"success","response":{"rate_limits":{"seven_day":{"utilization":1.6,"resets_at":"2026-12-31T15:00:00+00:00"},"five_hour":{"utilization":6,"resets_at":null},"seven_day_opus":null}}}}"#
let codexSays = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":100,"windowDurationMins":10080,"resetsAt":1798612714},"secondary":null}}}"#
let c = AILimits.parse(Data(claudeSays.utf8), from: .claude)
check(c == [AILimit(percent: 6, minutes: 300, resets: nil), AILimit(percent: 2, minutes: 10080, resets: Date(timeIntervalSince1970: 1_798_729_200))], "Claude's 5-hour and weekly (\(c ?? []))")
let x = AILimits.parse(Data(codexSays.utf8), from: .codex)
check(x == [AILimit(percent: 100, minutes: 10080, resets: Date(timeIntervalSince1970: 1_798_612_714))], "Codex's, on a plan with only a weekly one")
check(c?.map(\.name) == ["5-hour", "Weekly"] && AILimit(percent: 1, minutes: 43200).name == "30-day", "named for how long they last")
check(AILimits.parse(Data(#"{"id":1,"result":{}}"#.utf8), from: .codex) == nil && AILimits.parse(Data(#"{"type":"system"}"#.utf8), from: .claude) == nil, "skips lines about other things")
check(AILimits.parse(Data(#"{"id":2,"error":{"code":1}}"#.utf8), from: .codex) == [] && AILimits.parse(Data(#"{"type":"control_response","response":{"subtype":"error"}}"#.utf8), from: .claude) == [], "an error is an answer without limits")
check(AILimit(percent: 1, minutes: 300, resets: now.addingTimeInterval(7260)).resetsIn(now: now) == "2h 1m" && AILimit(percent: 1, minutes: 300, resets: now).resetsIn(now: now) == "", "when it starts again")
func said(_ d: Data) -> String? { String(decoding: d, as: UTF8.self).hasPrefix("yes") ? "yes" : nil }
check(AILimits.run("/bin/cat", [], saying: "no\nyes\n", answer: said) == "yes", "asks a program and hears the answer")
check(AILimits.run("/usr/bin/true", [], saying: String(repeating: "no\n", count: 50_000), answer: said) == nil && AILimits.run("/nowhere", [], saying: "", answer: said) == nil, "survives one that quits, or isn't there")
let began = Date()
check(AILimits.run("/bin/cat", [], saying: "no\n", within: 0.5, answer: said) == nil && Date().timeIntervalSince(began) < 3, "doesn't wait forever")

print("Running now")
let clock = Date()   // running is judged by when the log was really touched
s = await reader.read(now: clock)
check(s.tasks.map(\.title) == ["Fix checkout"] && s.tasks.first?.project == "shop", "a started Codex task, by its latest name")
let quiet = await reader.read(now: clock.addingTimeInterval(AIReader.silence + 60))
check(quiet.tasks.isEmpty, "gone after a long silence")
write(".codex/sessions/2026/01/01/rollout-2.jsonl", [meta("t2", source: #"{"subagent":"review"}"#), event(400, #""task_started""#)])
append(rollout, event(1, #""task_complete""#) + "\n")
s = await reader.read(now: clock)
check(s.tasks.isEmpty, "finished ones and Codex's own helpers don't show")
func session(_ id: String, _ status: String, pid: Int32) -> String {
    #"{"pid":\#(pid),"sessionId":"\#(id)","cwd":"/work/site","name":"Task \#(id)","status":"\#(status)","statusUpdatedAt":1000000,"promptedAt":2000000}"#
}
write(".claude/sessions/1.json", [session("busy", "busy", pid: getpid())])
write(".claude/sessions/2.json", [session("idle", "idle", pid: getpid())])
write(".claude/sessions/3.json", [session("asks", "waiting", pid: getpid())])
write(".claude/sessions/4.json", [session("dead", "busy", pid: 99_999_999)])
s = await reader.read(now: clock)
check(s.tasks.map(\.title) == ["Task asks", "Task busy"], "busy Claude sessions, the one that needs you first; not idle or crashed ones (\(s.tasks.map(\.title)))")
check(s.tasks.last?.since == Date(timeIntervalSince1970: 2000), "timed from when you asked")

print("Opening a chat")
check(AITask.link(.claude, id: "local_114afa37-aaaa")?.absoluteString == "claude://code/continue?session=local_114afa37-aaaa", "a Claude session from the app")
check(AITask.link(.codex, id: "01a2a3ef-108f-73c3-97b2-cbc0bfb6cb7c")?.absoluteString == "codex://threads/01a2a3ef-108f-73c3-97b2-cbc0bfb6cb7c", "a Codex thread")
check(AITask.link(.claude, id: nil) == nil && AITask.link(.claude, id: "33283995") == nil && AITask.link(.codex, id: "new") == nil && AITask.link(.claude, id: "local_1&source=x") == nil, "nothing that isn't an ID")
check(s.tasks.allSatisfy { $0.link == nil && $0.pid == getpid() }, "one from a terminal remembers its program instead")

print("Words")
check([0, 950, 1000, 12_345, 999_600, 1_250_000, 211_720_069, 2_000_000_000].map(AIModel.short) == ["0", "950", "1K", "12.3K", "1M", "1.2M", "212M", "2B"], "short numbers")
check(AIModel.elapsed(now, now: now) == "just now" && AIModel.elapsed(now, now: now.addingTimeInterval(3900)) == "1h 5m", "how long it's been")
check(IslandTab.allCases.prefix(3) == [.media, .today, .ai], "sits right after Today")

try? fm.removeItem(at: home)
print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
