import Foundation

/// What the Claude Code hooks last said about a session (keyed by its CLI session id).
struct HookState: Hashable, Sendable {
    enum Kind: String, Sendable {
        case working, permission, question, idle, failed
    }

    let kind: Kind
    let time: Date

    /// A hook-only "working" this old with no newer event means Claude died mid-turn.
    static let workingExpiresAfter: TimeInterval = 30 * 60

    /// The file the hook script writes: "<kind> <unix time>".
    init?(fileContents: String) {
        let parts = fileContents.split(separator: " ")
        guard parts.count == 2,
              let kind = Kind(rawValue: String(parts[0])),
              let seconds = TimeInterval(parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
        else { return nil }
        self.init(kind: kind, time: Date(timeIntervalSince1970: seconds))
    }

    init(kind: Kind, time: Date) {
        self.kind = kind
        self.time = time
    }

    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/QuickClaudeSwitch/hooks")

    static func loadAll(from directory: URL = directory) -> [String: HookState] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var states: [String: HookState] = [:]
        for file in files where !file.lastPathComponent.contains(".tmp.") {
            if let text = try? String(contentsOf: file, encoding: .utf8), let state = HookState(fileContents: text) {
                states[file.lastPathComponent] = state
            }
        }
        return states
    }
}

/// Puts our hook into ~/.claude/settings.json and takes it out again, leaving everything else as it was.
enum HooksInstaller {
    static let supportDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/QuickClaudeSwitch")
    static let settingsURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/settings.json")

    /// A shell comment at the end of each of our commands: uninstall removes those and nothing else.
    static let marker = "# QuickClaudeSwitch"

    /// Claude Code event → the argument our script gets. Tool events also take a matcher.
    static let events: [(event: String, argument: String, isToolEvent: Bool)] = [
        ("UserPromptSubmit", "working", false),
        ("PreToolUse", "pretool", true),
        ("PostToolUse", "working", true),
        ("PostToolUseFailure", "working", true),
        ("PermissionRequest", "permission", true),
        ("PermissionDenied", "working", true),
        ("Notification", "notification", false),
        ("Stop", "idle", false),
        ("StopFailure", "failed", false),
        ("SessionEnd", "end", false),
    ]

    /// Never fails and never blocks Claude: any problem just means no state is written.
    static let script = #"""
        #!/bin/sh
        # QuickClaudeSwitch status hook. Writes "<state> <unix time>" to hooks/<session id>.
        dir="${QCS_HOOKS_DIR:-$HOME/Library/Application Support/QuickClaudeSwitch/hooks}"
        input=$(cat)
        field() { printf '%s' "$input" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null; }
        sid=$(field session_id)
        case "$sid" in ''|*/*|.*) exit 0 ;; esac
        state=$1
        case "$state" in
          pretool)
            case "$(field tool_name)" in
              AskUserQuestion|ExitPlanMode) state=question ;;
              *) state=working ;;
            esac ;;
          notification)
            case "$(field notification_type)" in
              permission_prompt) state=permission ;;
              elicitation_dialog) state=question ;;
              *) exit 0 ;;
            esac ;;
          end)
            rm -f "$dir/$sid"
            exit 0 ;;
        esac
        mkdir -p "$dir" || exit 0
        tmp="$dir/$sid.tmp.$$"
        printf '%s %s\n' "$state" "$(date +%s)" > "$tmp" && mv -f "$tmp" "$dir/$sid"
        exit 0
        """#

    static func scriptURL(in support: URL = supportDirectory) -> URL {
        support.appending(path: "hook.sh")
    }

    static func isInstalled(settings: URL = settingsURL) -> Bool {
        guard let data = try? Data(contentsOf: settings), let text = String(data: data, encoding: .utf8) else { return false }
        return text.contains(marker)
    }

    /// Writes the script, backs up settings.json next to itself, adds our hooks once. Returns the backup's URL.
    @discardableResult
    static func install(settings: URL = settingsURL, support: URL = supportDirectory, now: Date = .now) throws -> URL? {
        let script = scriptURL(in: support)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Self.script.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        var root = try readSettings(settings)
        let backup = try backUp(settings, now: now)
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        let command = "\"\(script.path(percentEncoded: false))\""
        for (event, argument, isToolEvent) in events {
            var groups = removingOurs(from: hooks[event] as? [[String: Any]] ?? [])
            var group: [String: Any] = ["hooks": [["type": "command", "command": "\(command) \(argument) \(marker)", "timeout": 5]]]
            if isToolEvent { group["matcher"] = "*" }
            groups.append(group)
            hooks[event] = groups
        }
        root["hooks"] = hooks
        try writeSettings(root, to: settings)
        return backup
    }

    /// Removes only our entries; the script and state files stay (harmless, and a reinstall reuses them).
    @discardableResult
    static func uninstall(settings: URL = settingsURL, now: Date = .now) throws -> URL? {
        var root = try readSettings(settings)
        guard var hooks = root["hooks"] as? [String: Any] else { return nil }
        let backup = try backUp(settings, now: now)
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]] else { continue }
            let kept = removingOurs(from: groups)
            if kept.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = kept }
        }
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
        try writeSettings(root, to: settings)
        return backup
    }

    private static func removingOurs(from groups: [[String: Any]]) -> [[String: Any]] {
        groups.compactMap { group in
            guard let entries = group["hooks"] as? [[String: Any]] else { return group }
            let kept = entries.filter { !(($0["command"] as? String)?.contains(marker) ?? false) }
            if kept.count == entries.count { return group }
            if kept.isEmpty { return nil }
            var copy = group
            copy["hooks"] = kept
            return copy
        }
    }

    /// A missing file is an empty one; a file that isn't a JSON object is an error, and stays untouched.
    private static func readSettings(_ url: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        return root
    }

    private static func writeSettings(_ root: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private static func backUp(_ url: URL, now: Date) throws -> URL? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let stamp = Int(now.timeIntervalSince1970)
        let backup = url.deletingLastPathComponent().appending(path: "settings.json.qcs-backup-\(stamp)")
        // Two clicks in one second: keep the older copy, it's the one from before our change.
        if !FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.copyItem(at: url, to: backup)
        }
        return backup
    }
}
