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

        var id: String {
            switch self {
            case .section(let title, _): "section:\(title)"
            case .group(let index): "group:\(index)"
            case .session(let session): "session:\(session.id)"
            }
        }

        var isSelectable: Bool {
            if case .section = self { false } else { true }
        }
    }

    struct GroupInfo {
        let name: String
        let total: Int
        let waiting: Int
        let working: Int
    }

    static let sessionsPerGroup = 3

    let store: SessionStore

    var query = "" {
        didSet { if query != oldValue { selectFirst() } }
    }

    /// The project the user went into (`projects.count` = "no project"); nil at the top level.
    private(set) var currentGroup: Int?

    var selectedID: Row.ID?

    private(set) var projects: [Project] = []
    private var matcher = ProjectMatcher(projects: [], environments: [])

    /// Bumped on every show, so the view can put the cursor back into the search field.
    private(set) var showCount = 0

    @ObservationIgnored var onOpen: (Session) -> Void = { _ in }
    @ObservationIgnored var onOpenSettings: () -> Void = {}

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
            waiting: mine.filter { Self.needsYou($0) }.count,
            working: mine.filter { $0.status == .working }.count
        )
    }

    private var live: [Session] { store.sessions.filter { !$0.isArchived } }

    private static func needsYou(_ session: Session) -> Bool {
        session.status == .waiting || session.status == .failed
    }

    var rows: [Row] {
        let live = self.live
        let q = query.trimmingCharacters(in: .whitespaces)

        if !q.isEmpty {
            let scope = currentGroup.map { group in live.filter { self.group(of: $0) == group } } ?? live
            let hits = scope.filter { $0.searchText.localizedCaseInsensitiveContains(q) }
            return [.section("Найдено", count: hits.count)] + hits.map(Row.session)
        }

        if let currentGroup {
            let mine = live.filter { group(of: $0) == currentGroup }
            return [.section(groupName(currentGroup), count: mine.count)] + mine.map(Row.session)
        }

        var rows: [Row] = []
        let waiting = live.filter(Self.needsYou)
        if !waiting.isEmpty {
            rows.append(.section("Ждут тебя", count: waiting.count))
            rows += waiting.map(Row.session)
        }
        var byGroup: [Int: [Session]] = [:]
        for session in live where !Self.needsYou(session) {
            byGroup[group(of: session), default: []].append(session)
        }
        for group in 0...noProjectGroup {
            let recent = byGroup[group] ?? []
            if group == noProjectGroup && recent.isEmpty { continue }
            rows.append(.group(group))
            rows += recent.prefix(Self.sessionsPerGroup).map(Row.session)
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
        matcher = ProjectMatcher(projects: projects, environments: environments)
        currentGroup = nil
        query = ""
        let firstWaiting = live.first(where: Self.needsYou).map { Row.session($0).id }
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
            case .section: break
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

    private func selectFirst() {
        selectedID = rows.first(where: \.isSelectable)?.id
    }
}
