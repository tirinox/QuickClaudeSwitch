import Foundation
import Testing
@testable import QuickClaudeSwitch

/// Sessions active `minutesAgo` before now; `waiting` gives a "blocked" summary.
private func make(_ id: String, _ title: String, minutesAgo: Int, waiting: Bool = false) throws -> Session {
    let ms = Int((Date.now.timeIntervalSince1970 - Double(minutesAgo * 60)) * 1000)
    let summary = waiting ? #","postTurnSummary":{"status_category":"blocked"}"# : ""
    let json = #"{"sessionId":"\#(id)","title":"\#(title)","lastActivityAt":\#(ms),"lastFocusedAt":\#(ms)\#(summary)}"#
    return try JSONDecoder().decode(Session.self, from: Data(json.utf8))
}

@MainActor
struct LauncherModelTests {
    let model: LauncherModel
    let opened: Box

    final class Box { var ids: [String] = [] }

    init() throws {
        // Newest first, as SessionStore keeps them.
        let store = SessionStore(sessions: [
            try make("a", "Alpha", minutesAgo: 1),
            try make("b", "Beta", minutesAgo: 2, waiting: true),
            try make("c", "Gamma", minutesAgo: 3),
        ])
        model = LauncherModel(store: store)
        let box = Box()
        opened = box
        model.onOpen = { box.ids.append($0.id) }
    }

    @Test func showSelectsFirstWaitingSession() {
        model.query = "leftover"
        model.prepareForShow()
        #expect(model.query == "")
        #expect(model.selectedID == "b")
    }

    @Test func arrowsMoveAndStopAtEnds() {
        model.selectedID = "a"
        #expect(model.handle(.up))
        #expect(model.selectedID == "a")
        model.handle(.down)
        model.handle(.down)
        model.handle(.down)
        #expect(model.selectedID == "c")
        model.handle(.up)
        #expect(model.selectedID == "b")
    }

    @Test func enterOpensSelected() {
        model.selectedID = "c"
        model.handle(.enter)
        #expect(opened.ids == ["c"])
    }

    @Test func enterWithSelectionFilteredOutOpensTopRow() {
        model.selectedID = "a"
        model.query = "gam"
        model.selectedID = "a" // no longer visible
        model.handle(.enter)
        #expect(opened.ids == ["c"])
    }

    @Test func commandDigitOpensThatRow() {
        model.handle(.commandDigit(2))
        model.handle(.commandDigit(9)) // no 9th row: nothing
        #expect(opened.ids == ["b"])
    }

    @Test func typingFiltersAndSelectsFirstMatch() {
        model.query = "ta"
        #expect(model.visible.map(\.id) == ["b"])
        #expect(model.selectedID == "b")
    }

    @Test func escapeClearsSearchThenLetsWindowClose() {
        model.query = "be"
        #expect(model.handle(.escape))
        #expect(model.query == "")
        #expect(!model.handle(.escape))
    }
}
