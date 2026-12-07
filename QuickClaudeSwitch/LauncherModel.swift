import Foundation
import Observation

/// What the launcher window shows and how keys move through it. No AppKit, so tests drive it directly.
@MainActor
@Observable
final class LauncherModel {
    enum Key: Equatable {
        case up, down, left, right, tab, enter, escape
        case commandDigit(Int)
        /// ⌘,
        case settings
        case optionDigit(Int)
    }

    enum Row: Identifiable, Equatable {
        case section(String, count: Int)
        /// A project; `projects.count` stands for "no project".
        case group(Int)
        case session(Session)
        /// "New session" in one of the current project's folders.
        case newSession(NewSessionTarget)

        var id: String {
            switch self {
            case .section(let title, _): "section:\(title)"
            case .group(let index): "group:\(index)"
            case .session(let session): "session:\(session.id)"
            case .newSession(let target): "new:\(target.folder)"
            }
        }

        var isSelectable: Bool {
            if case .section = self { false } else { true }
        }
    }

    struct NewSessionTarget: Equatable {
        /// The environment's name, or the folder's own name.
        let label: String
        let folder: String
    }

    struct GroupInfo {
        let name: String
        let total: Int
        let waiting: Int
        let working: Int
    }

    static let sessionsPerGroup = 3
    static let recentCount = 5

    let store: SessionStore

    var query = "" {
        didSet { if query != oldValue { selectFirst() } }
    }

    /// The project the user went into (`projects.count` = "no project"); nil at the top level.
    private(set) var currentGroup: Int?

    var selectedID: Row.ID?

    private(set) var projects: [Project] = []
    private var environments: [ClaudeEnvironment] = []
    private var matcher = ProjectMatcher(projects: [], environments: [])
    /// Where a new session can start, gathered on show; search offers the ones whose name matches.
    private var knownFolders: [NewSessionTarget] = []

    /// Bumped on every show, so the view can put the cursor back into the search field.
    private(set) var showCount = 0

    @ObservationIgnored var onOpen: (Session) -> Void = { _ in }
    @ObservationIgnored var onOpenSettings: () -> Void = {}
    @ObservationIgnored var onNewSession: (URL) -> Void = { _ in }
    @ObservationIgnored var folderExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }

    /// Read on every show, so edits to projects.json apply without a restart.
    @ObservationIgnored var loadProjects: () -> ([Project], [ClaudeEnvironment]) = {
        let environments = ClaudeEnvironment.load()
        return (ProjectConfig.load(environments: environments), environments)
    }

    init(store: SessionStore) {
        self.store = store
    }

    // MARK: Contents

    var noProjectGroup: Int { projects.count }

    func group(of session: Session) -> Int {
        matcher.project(for: session) ?? noProjectGroup
    }

    func groupName(_ group: Int) -> String {
        projects.indices.contains(group) ? projects[group].name : "Без проекта"
    }

    func info(_ group: Int) -> GroupInfo {
        let mine = live.filter { self.group(of: $0) == group }
        return GroupInfo(
            name: groupName(group),
            total: mine.count,
            waiting: mine.filter(\.needsYou).count,
            working: mine.filter { $0.status == .working }.count
        )
    }

    private var live: [Session] { store.sessions.filter { !$0.isArchived } }

    /// Where a new session of the project can start: its environments' folders, then its own folders.
    func newSessionTargets(_ group: Int) -> [NewSessionTarget] {
        guard projects.indices.contains(group) else { return [] }
        let project = projects[group]
        var targets: [NewSessionTarget] = []
        for ref in project.environments {
            for env in environments where (env.name == ref || env.id == ref) && !env.cwd.isEmpty {
                targets.append(NewSessionTarget(label: env.name, folder: env.cwd))
            }
        }
        for folder in project.folders {
            let path = (folder as NSString).expandingTildeInPath
            targets.append(NewSessionTarget(label: (path as NSString).lastPathComponent, folder: path))
        }
        var seen = Set<String>()
        return targets.filter { seen.insert($0.folder).inserted }
    }

    /// The Claude app's own link for a new Code session in a folder (a draft: nothing starts until you send).
    static func newSessionURL(folder: String) -> URL {
        var components = URLComponents()
        components.scheme = "claude"
        components.host = "code"
        components.path = "/new"
        components.queryItems = [URLQueryItem(name: "folder", value: folder)]
        // The app reads the query with URLSearchParams, which turns a bare "+" into a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    private static let ruToEn: [Character: Character] = Dictionary(uniqueKeysWithValues:
        zip("ёйцукенгшщзхъфывапролджэячсмитьбю", "`qwertyuiop[]asdfghjkl;'zxcvbnm,."))

    /// The same keys pressed on the English layout: "сдфгву" → "claude".
    static func qwerty(_ s: String) -> String {
        String(s.lowercased().map { ruToEn[$0] ?? $0 })
    }

    var rows: [Row] {
        let live = self.live
        let q = query.trimmingCharacters(in: .whitespaces)

        if !q.isEmpty {
            let scope = currentGroup.map { group in live.filter { self.group(of: $0) == group } } ?? live
            // Typed on the Russian layout by mistake? Also look for what the same keys spell in English.
            let qs = Set([q, Self.qwerty(q)])
            func hit(_ text: String) -> Bool { qs.contains { text.localizedCaseInsensitiveContains($0) } }
            let hits = scope.filter { hit($0.searchText) }
            let starts = knownFolders.filter { target in
                (currentGroup.map { (matcher.project(forFolder: target.folder) ?? noProjectGroup) == $0 } ?? true)
                    && (hit(target.label) || hit((target.folder as NSString).lastPathComponent))
            }
            return starts.prefix(3).map(Row.newSession) + [.section("Найдено", count: hits.count)] + hits.map(Row.session)
        }

        if let currentGroup {
            let mine = live.filter { group(of: $0) == currentGroup }
            return [.section(groupName(currentGroup), count: mine.count)]
                + newSessionTargets(currentGroup).map(Row.newSession)
                + mine.map(Row.session)
        }

        // Top level: what you worked on last, then what waits for you and isn't among those,
        // then each project's next most recent. A session is listed once.
        var rows: [Row] = []
        let recent = Array(live.prefix(Self.recentCount))
        if !recent.isEmpty {
            rows.append(.section("Недавние", count: recent.count))
            rows += recent.map(Row.session)
        }
        var shown = Set(recent.map(\.id))
        let waiting = live.filter { $0.needsYou && !shown.contains($0.id) }
        if !waiting.isEmpty {
            rows.append(.section("Ждут тебя", count: waiting.count))
            rows += waiting.map(Row.session)
        }
        shown.formUnion(waiting.map(\.id))
        var byGroup: [Int: [Session]] = [:]
        for session in live {
            byGroup[group(of: session), default: []].append(session)
        }
        for group in 0...noProjectGroup {
            let mine = byGroup[group] ?? []
            if group == noProjectGroup && mine.isEmpty { continue }
            rows.append(.group(group))
            rows += mine.filter { !shown.contains($0.id) }.prefix(Self.sessionsPerGroup).map(Row.session)
        }
        return rows
    }

    /// Rows with the ⌘ number of each of the first nine sessions.
    var numberedRows: [(row: Row, number: Int?)] {
        var count = 0
        return rows.map { row in
            guard case .session = row, count < 9 else { return (row, nil) }
            count += 1
            return (row, count)
        }
    }

    // MARK: Actions

    /// Empty search, top level, the first waiting session selected: the common case is hotkey + ↵.
    func prepareForShow() {
        let (projects, environments) = loadProjects()
        self.projects = projects
        self.environments = environments
        matcher = ProjectMatcher(projects: projects, environments: environments)
        knownFolders = gatherFolders()
        currentGroup = nil
        query = ""
        let firstWaiting = live.first(where: \.needsYou).map { Row.session($0).id }
        selectedID = firstWaiting ?? rows.first(where: \.isSelectable)?.id
        showCount += 1
    }

    func enter(_ group: Int) {
        guard (0...noProjectGroup).contains(group) else { return }
        currentGroup = group
        query = ""
        selectFirst()
    }

    func back() {
        guard let group = currentGroup else { return }
        currentGroup = nil
        query = ""
        selectedID = Row.group(group).id
    }

    func activate(_ row: Row) {
        switch row {
        case .session(let session): onOpen(session)
        case .group(let group): enter(group)
        case .newSession(let target): onNewSession(Self.newSessionURL(folder: target.folder))
        case .section: break
        }
    }

    /// Returns false for a key that isn't ours: it goes on to the search field,
    /// or, for Esc at the top level with an empty search, closes the window.
    func handle(_ key: Key) -> Bool {
        let selectable = rows.filter(\.isSelectable)
        // A selection that left the list (filtered out, archived) falls back to the top row.
        let current = selectable.firstIndex { $0.id == selectedID } ?? (selectable.isEmpty ? nil : 0)

        switch key {
        case .up, .down:
            guard let current else { return true }
            let next = min(max(current + (key == .down ? 1 : -1), 0), selectable.count - 1)
            selectedID = selectable[next].id

        case .enter:
            if let current { activate(selectable[current]) }

        case .right, .tab:
            // → moves the text cursor while there is text; Tab always means "go in".
            if key == .right && !query.isEmpty { return false }
            guard currentGroup == nil, let current else { return true }
            switch selectable[current] {
            case .group(let group): enter(group)
            case .session(let session): enter(group(of: session))
            case .section, .newSession: break
            }

        case .left:
            guard query.isEmpty, currentGroup != nil else { return false }
            back()

        case .escape:
            if !query.isEmpty {
                query = ""
            } else if currentGroup != nil {
                back()
            } else {
                return false
            }

        case .commandDigit(let n):
            if let row = numberedRows.first(where: { $0.number == n })?.row { activate(row) }

        case .settings:
            onOpenSettings()

        case .optionDigit(let n):
            if projects.indices.contains(n - 1) { enter(n - 1) }
        }
        return true
    }

    /// Projects' folders, every environment's, then wherever sessions ran (a worktree's repo, not the worktree);
    /// only folders that still exist.
    private func gatherFolders() -> [NewSessionTarget] {
        var targets = projects.indices.flatMap(newSessionTargets)
        targets += environments.map { NewSessionTarget(label: $0.name, folder: $0.cwd) }
        targets += live.map { $0.originCwd ?? $0.cwd }
            .filter { !$0.contains("/.claude/worktrees/") }
            .map { NewSessionTarget(label: ($0 as NSString).lastPathComponent, folder: $0) }
        var seen = Set<String>()
        return targets.filter { !$0.folder.isEmpty && seen.insert($0.folder).inserted && folderExists($0.folder) }
    }

    private func selectFirst() {
        selectedID = rows.first(where: \.isSelectable)?.id
    }
}
