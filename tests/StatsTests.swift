// Checks what the anonymous count sends. Run with scripts/test.sh.
import Foundation

@MainActor
func check(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL: \(message)"); exit(1) }
}

@MainActor
func runTests() {
    let id = "11111111-2222-3333-4444-555555555555"
    let s = Stats.signal(type: "Veylit.active", extra: ["fromVersion": "2.2.0"], installID: id, session: "S", test: true)
    check(Set(s.keys) == ["appID", "clientUser", "sessionID", "type", "isTestMode", "payload"], "only the expected top-level fields")
    let user = s["clientUser"] as? String ?? ""
    check(user.count == 64 && !user.contains(id), "install ID is hashed before it leaves")
    check(user == Stats.hash(id), "hash is stable for the same install")
    let payload = s["payload"] as? [String: String] ?? [:]
    check(Set(payload.keys) == ["appVersion", "systemVersion", "architecture", "installedWith", "fromVersion"], "payload holds versions and chip only")
    check(["arm64", "x86_64"].contains(payload["architecture"] ?? ""), "architecture value")
    check(s["isTestMode"] as? Bool == true, "test mode flag")
    check(JSONSerialization.isValidJSONObject([s]), "body is valid JSON")
    check(!Stats.appID.isEmpty, "app ID is set")
    P.set(false, "shareAnonymousStats")
    check(!Stats.enabled, "the off switch stops sending")
    P.defaults.removeObject(forKey: "shareAnonymousStats")
    print("PASS: anonymous count sends a hashed ID and version numbers only; off switch works")
    exit(0)
}

DispatchQueue.main.async { MainActor.assumeIsolated { runTests() } }
dispatchMain()
