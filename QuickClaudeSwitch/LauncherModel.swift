import Foundation
import Observation

/// What the launcher window shows and how keys move through it. No AppKit, so tests drive it directly.
@MainActor
@Observable
final class LauncherModel {
    enum Key: Equatable {
        case up, down, enter, escape
        case commandDigit(Int)
    }

    let store: SessionStore

    var query = "" {
        didSet { if query != oldValue { selectedID = visible.first?.id } }
    }

    var selectedID: Session.ID?

    /// Bumped on every show, so the view can put the cursor back into the search field.
    private(set) var showCount = 0

    @ObservationIgnored var onOpen: (Session) -> Void = { _ in }

    init(store: SessionStore) {
        self.store = store
    }

    var visible: [Session] {
        let live = store.sessions.filter { !$0.isArchived }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return live }
        return live.filter { $0.searchText.localizedCaseInsensitiveContains(q) }
    }

    /// Empty search and the first waiting session selected: the common case is hotkey + ↵.
    func prepareForShow() {
        query = ""
        let list = visible
        selectedID = (list.first { $0.status == .waiting } ?? list.first)?.id
        showCount += 1
    }

    /// Returns false for a key the window should handle itself: Esc on an empty search closes it.
    func handle(_ key: Key) -> Bool {
        let list = visible
        // A selection that left the list (filtered out, archived) falls back to the top row.
        let current = list.firstIndex { $0.id == selectedID } ?? (list.isEmpty ? nil : 0)

        switch key {
        case .up, .down:
            guard let current else { return true }
            let next = min(max(current + (key == .down ? 1 : -1), 0), list.count - 1)
            selectedID = list[next].id
        case .enter:
            if let current { onOpen(list[current]) }
        case .escape:
            guard !query.isEmpty else { return false }
            query = ""
        case .commandDigit(let n):
            if list.indices.contains(n - 1) { onOpen(list[n - 1]) }
        }
        return true
    }
}
