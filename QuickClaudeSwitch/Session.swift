import Foundation

/// One Claude desktop-app session, read from `claude-code-sessions/<acc>/<org>/local_*.json`.
struct Session: Identifiable, Hashable, Sendable {
    enum Status: Sendable {
        case waiting, failed, working, unread, sleeping
    }

    let id: String
    var cliSessionId: String?
    var title: String
    var cwd: String
    /// Where the session started; differs from `cwd` in a worktree.
    var originCwd: String?
    var environmentId: String?
    var branch: String?
    var createdAt: Date
    var lastActivityAt: Date
    var lastFocusedAt: Date?
    var turns: Int
    var isArchived: Bool
    var isStarred: Bool
    var turnOpen: Bool
    var hasError: Bool
    var statusCategory: String?
    var statusDetail: String?
    var needsAction: String?
    var previousTitles: [String]
    /// Set by SessionStore from the hook state files; not part of the session file.
    var hook: HookState?

    var url: URL { URL(string: "claude://claude.ai/epitaxy/\(id)")! }

    /// "Waiting" and "unread" this long after the last activity count as sleeping: abandoned, not pending.
    static let staleAfter: TimeInterval = 5 * 24 * 3600

    var status: Status { status(now: .now) }

    /// File-only rules (DESIGN.md §2). Hooks will add "waiting for permission" later.
    /// An open turn wins over a "blocked" summary: that summary is from the previous turn.
    func status(now: Date) -> Status {
        if let hook, now.timeIntervalSince(hook.time) < Self.staleAfter {
            switch hook.kind {
            case .permission, .question: return .waiting
            case .failed: return .failed
            case .working, .idle: break
            }
        }
        if turnOpen || isWorkingByHook(now: now) { return .working }
        if hasError { return .failed }
        if now.timeIntervalSince(lastActivityAt) > Self.staleAfter { return .sleeping }
        if statusCategory == "blocked" || !(needsAction ?? "").isEmpty { return .waiting }
        if lastFocusedAt.map({ lastActivityAt > $0 }) ?? true { return .unread }
        return .sleeping
    }

    /// Belongs in "Ждут тебя": a question, a permission prompt or a failure.
    var needsYou: Bool {
        let status = status
        return status == .waiting || status == .failed
    }

    private func isWorkingByHook(now: Date) -> Bool {
        guard let hook, hook.kind == .working else { return false }
        return now.timeIntervalSince(hook.time) < HookState.workingExpiresAfter
    }

    /// The second line of a row: the question to the user, else what the last turn did.
    var subtitle: String? {
        if hook?.kind == .permission, status == .waiting { return "Ждёт разрешения" }
        if let q = needsAction, !q.isEmpty { return q }
        if hook?.kind == .question, status == .waiting { return "Задаёт вопрос" }
        return statusDetail
    }

    var searchText: String {
        ([title, cwd, branch ?? "", subtitle ?? ""] + previousTitles).joined(separator: " ")
    }
}

extension Session: Decodable {
    private enum Key: String, CodingKey {
        case sessionId, cliSessionId, title, cwd, originCwd, startedFromEnvironmentId, envScopeId, branch
        case createdAt, lastActivityAt, lastFocusedAt, completedTurns, isArchived, isStarred
        case turnOpenAt, error, postTurnSummary, previousTitles
    }

    private enum SummaryKey: String, CodingKey {
        case statusCategory = "status_category", statusDetail = "status_detail", needsAction = "needs_action"
    }

    /// Only `sessionId` is required. Any other field that is missing or of an unexpected
    /// type is dropped alone, so a format change in the app doesn't lose the session.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func opt<T: Decodable>(_ key: Key) -> T? { try? c.decodeIfPresent(T.self, forKey: key) }
        func date(_ key: Key) -> Date? { (opt(key) as Double?).map { Date(timeIntervalSince1970: $0 / 1000) } }
        let summary = try? c.nestedContainer(keyedBy: SummaryKey.self, forKey: .postTurnSummary)
        func sum(_ key: SummaryKey) -> String? { summary.flatMap { try? $0.decodeIfPresent(String.self, forKey: key) } }

        id = try c.decode(String.self, forKey: .sessionId)
        cliSessionId = opt(.cliSessionId)
        title = opt(.title) ?? "Без названия"
        cwd = opt(.cwd) ?? ""
        originCwd = opt(.originCwd)
        environmentId = opt(.startedFromEnvironmentId) ?? opt(.envScopeId)
        branch = opt(.branch)
        createdAt = date(.createdAt) ?? .distantPast
        lastActivityAt = date(.lastActivityAt) ?? createdAt
        lastFocusedAt = date(.lastFocusedAt)
        turns = opt(.completedTurns) ?? 0
        isArchived = opt(.isArchived) ?? false
        isStarred = opt(.isStarred) ?? false
        turnOpen = date(.turnOpenAt) != nil
        hasError = (opt(.error) as String?).map { !$0.isEmpty } ?? false
        statusCategory = sum(.statusCategory)
        statusDetail = sum(.statusDetail)
        needsAction = sum(.needsAction)
        previousTitles = opt(.previousTitles) ?? []
        hook = nil
    }
}
