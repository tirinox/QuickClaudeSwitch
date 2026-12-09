import Foundation
import Observation

/// One plan limit: "5ч", "Неделя", or a per-model weekly window such as "Fable".
struct UsageLimit: Equatable {
    let name: String
    /// 0…100.
    let percent: Double
    let resetsAt: Date?
}

/// Plan limits, as Claude Code reads them from `api/oauth/usage` (undocumented; may change).
@MainActor
@Observable
final class UsageMeter {
    private(set) var limits: [UsageLimit] = []
    /// When the shown numbers were taken; set only for the stale fallback.
    private(set) var staleSince: Date?
    @ObservationIgnored private var lastFetch = Date.distantPast

    /// Called on every show; asks the server at most once a minute.
    func refresh() {
        guard Date.now.timeIntervalSince(lastFetch) > 60 else { return }
        lastFetch = .now
        Task {
            if let fresh = await Self.fetch(), !fresh.isEmpty {
                limits = fresh
                staleSince = nil
            } else if let (sample, time) = Self.lastSample() {
                limits = sample
                staleSince = time
            }
        }
    }

    // MARK: Server

    nonisolated static func fetch() async -> [UsageLimit]? {
        guard let token = oauthToken() else { return nil }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    /// Claude Code's login, read through `/usr/bin/security`: Claude Code writes the item with that
    /// tool, so it is on the item's access list and macOS never asks. Reading it ourselves made macOS
    /// ask again whenever Claude Code rewrote the item on token refresh or the app was rebuilt.
    /// ponytail: no token refresh; an expired token means the fallback until Claude Code refreshes it.
    nonisolated static func oauthToken() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = json["claudeAiOauth"] as? [String: Any]
        else { return nil }
        return oauth["accessToken"] as? String
    }

    /// `five_hour` and `seven_day` are `{utilization, resets_at}`; `limits[]` rows with
    /// `scope.model.display_name` are the per-model weekly windows (`percent`, `resets_at`).
    nonisolated static func parse(_ data: Data) -> [UsageLimit] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var result: [UsageLimit] = []
        for (key, name) in [("five_hour", "5ч"), ("seven_day", "Неделя")] {
            if let window = json[key] as? [String: Any], let percent = number(window["utilization"]) {
                result.append(UsageLimit(name: name, percent: percent, resetsAt: date(window["resets_at"])))
            }
        }
        for row in json["limits"] as? [[String: Any]] ?? [] {
            guard let model = (row["scope"] as? [String: Any])?["model"] as? [String: Any],
                  let name = model["display_name"] as? String,
                  let percent = number(row["percent"] ?? row["utilization"])
            else { continue }
            result.append(UsageLimit(name: name, percent: percent, resetsAt: date(row["resets_at"])))
        }
        return result
    }

    // MARK: Fallback: the Claude app's own occasional samples (no per-model windows, no reset times)

    nonisolated static func lastSample(
        file: URL = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Claude/plan-usage-history.json")
    ) -> ([UsageLimit], Date)? {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let last = (json["samples"] as? [[String: Any]])?.last,
              let ms = number(last["t"]),
              let usage = last["u"] as? [String: Any]
        else { return nil }
        let limits = [("fh", "5ч"), ("sd", "Неделя")].compactMap { key, name in
            number(usage[key]).map { UsageLimit(name: name, percent: $0, resetsAt: nil) }
        }
        return limits.isEmpty ? nil : (limits, Date(timeIntervalSince1970: ms / 1000))
    }

    private nonisolated static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    /// Unix seconds or ISO 8601, with or without fractions.
    private nonisolated static func date(_ value: Any?) -> Date? {
        if let seconds = number(value) { return Date(timeIntervalSince1970: seconds) }
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
