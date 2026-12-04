import Foundation
import Testing
@testable import QuickClaudeSwitch

private func tempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "qcs-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func json(_ data: Data) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

/// Runs the real hook script with `input` on stdin, writing into `dir`.
private func runHook(_ argument: String, input: String, dir: URL) throws {
    let script = dir.appending(path: "hook.sh")
    try HooksInstaller.script.write(to: script, atomically: true, encoding: .utf8)
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = [script.path, argument]
    process.environment = ["QCS_HOOKS_DIR": dir.appending(path: "hooks").path, "PATH": "/usr/bin:/bin"]
    let stdin = Pipe()
    process.standardInput = stdin
    try process.run()
    stdin.fileHandleForWriting.write(Data(input.utf8))
    try stdin.fileHandleForWriting.close()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
}

struct HookScriptTests {
    @Test(arguments: [
        ("working", #"{"session_id":"s1","hook_event_name":"UserPromptSubmit"}"#, "working"),
        ("pretool", #"{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"ls"}}"#, "working"),
        ("pretool", #"{"session_id":"s1","tool_name":"AskUserQuestion","tool_input":{}}"#, "question"),
        ("permission", #"{"session_id":"s1","tool_name":"Bash"}"#, "permission"),
        ("notification", #"{"session_id":"s1","notification_type":"permission_prompt","message":"m"}"#, "permission"),
        ("idle", #"{"session_id":"s1"}"#, "idle"),
        ("failed", #"{"session_id":"s1","error":"x"}"#, "failed"),
    ])
    func writesState(argument: String, input: String, expected: String) throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try runHook(argument, input: input, dir: dir)
        let states = HookState.loadAll(from: dir.appending(path: "hooks"))
        #expect(states["s1"]?.kind.rawValue == expected)
        #expect(abs(states["s1"]!.time.timeIntervalSinceNow) < 60)
    }

    @Test func otherNotificationsAndBadIdsWriteNothing() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try runHook("notification", input: #"{"session_id":"s1","notification_type":"idle_prompt"}"#, dir: dir)
        try runHook("working", input: #"{"session_id":"../evil"}"#, dir: dir)
        try runHook("working", input: "not json", dir: dir)
        #expect(HookState.loadAll(from: dir.appending(path: "hooks")).isEmpty)
    }

    @Test func sessionEndRemovesState() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try runHook("working", input: #"{"session_id":"s1"}"#, dir: dir)
        try runHook("end", input: #"{"session_id":"s1"}"#, dir: dir)
        #expect(HookState.loadAll(from: dir.appending(path: "hooks")).isEmpty)
    }
}

struct HooksInstallerTests {
    let existing = #"""
        {"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"/other/stop-hook","timeout":5}]}]}}
        """#

    @Test func installKeepsEverythingElseAndIsIdempotent() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = dir.appending(path: "settings.json")
        try Data(existing.utf8).write(to: settings)

        let backup = try HooksInstaller.install(settings: settings, support: dir.appending(path: "support"))
        try HooksInstaller.install(settings: settings, support: dir.appending(path: "support"))

        #expect(try Data(contentsOf: #require(backup)) == Data(existing.utf8))
        let root = try json(Data(contentsOf: settings))
        #expect(root["theme"] as? String == "dark")
        let hooks = try #require(root["hooks"] as? [String: [[String: Any]]])
        #expect(Set(hooks.keys) == Set(HooksInstaller.events.map(\.event)))
        let stop = try #require(hooks["Stop"])
        #expect(stop.count == 2) // theirs + ours, ours not duplicated
        #expect(((stop[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String) == "/other/stop-hook")
        #expect(hooks["PreToolUse"]?.first?["matcher"] as? String == "*")
        #expect(HooksInstaller.isInstalled(settings: settings))
        #expect(FileManager.default.isExecutableFile(atPath: HooksInstaller.scriptURL(in: dir.appending(path: "support")).path))
    }

    @Test func uninstallRemovesOnlyOurs() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = dir.appending(path: "settings.json")
        try Data(existing.utf8).write(to: settings)
        try HooksInstaller.install(settings: settings, support: dir.appending(path: "support"))
        try HooksInstaller.uninstall(settings: settings)

        let root = try json(Data(contentsOf: settings))
        let hooks = try #require(root["hooks"] as? [String: [[String: Any]]])
        #expect(Array(hooks.keys) == ["Stop"])
        #expect(hooks["Stop"]?.count == 1)
        #expect(!HooksInstaller.isInstalled(settings: settings))
    }

    @Test func brokenSettingsAreLeftAlone() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = dir.appending(path: "settings.json")
        try Data("{oops".utf8).write(to: settings)
        #expect(throws: (any Error).self) {
            try HooksInstaller.install(settings: settings, support: dir.appending(path: "support"))
        }
        #expect(try String(contentsOf: settings, encoding: .utf8) == "{oops")
    }
}

struct HookStatusTests {
    private func session(turnOpen: Bool = false, hook: HookState.Kind?, hookAge: TimeInterval = 10) throws -> (Session, Date) {
        let now = Date(timeIntervalSince1970: 100_000)
        let ms = Int((now.timeIntervalSince1970 - 60) * 1000)
        let open = turnOpen ? #","turnOpenAt":\#(ms)"# : ""
        var s = try JSONDecoder().decode(Session.self, from: Data(#"""
            {"sessionId":"local_1","cliSessionId":"c1","lastActivityAt":\#(ms),"lastFocusedAt":\#(ms)\#(open)}
            """#.utf8))
        s.hook = hook.map { HookState(kind: $0, time: now - hookAge) }
        return (s, now)
    }

    @Test func permissionWinsOverOpenTurn() throws {
        let (s, now) = try session(turnOpen: true, hook: .permission)
        #expect(s.status(now: now) == .waiting)
    }

    @Test func hookWorkingCountsUntilItGoesStale() throws {
        let (fresh, now) = try session(hook: .working)
        #expect(fresh.status(now: now) == .working)
        let (stale, now2) = try session(hook: .working, hookAge: HookState.workingExpiresAfter + 1)
        #expect(stale.status(now: now2) == .sleeping)
    }

    @Test func idleHookLeavesFileRules() throws {
        let (s, now) = try session(hook: .idle)
        #expect(s.status(now: now) == .sleeping)
    }

    @Test func failedHook() throws {
        let (s, now) = try session(hook: .failed)
        #expect(s.status(now: now) == .failed)
    }

    @Test func parsesStateFile() {
        #expect(HookState(fileContents: "permission 1700000000\n") == HookState(kind: .permission, time: Date(timeIntervalSince1970: 1_700_000_000)))
        #expect(HookState(fileContents: "garbage") == nil)
        #expect(HookState(fileContents: "unknown 1") == nil)
    }

    @MainActor
    @Test func storeAppliesStatesByCliSessionId() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (s, _) = try session(hook: nil)
        try "question \(Int(Date.now.timeIntervalSince1970))\n".write(to: dir.appending(path: "c1"), atomically: true, encoding: .utf8)
        let store = SessionStore(sessions: [s])
        store.reloadHooks(from: dir)
        #expect(store.sessions.first?.hook?.kind == .question)
        #expect(store.sessions.first?.subtitle == "Задаёт вопрос")
    }
}
