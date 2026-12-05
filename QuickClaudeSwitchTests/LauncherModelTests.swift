import Foundation
import Testing
@testable import QuickClaudeSwitch

/// A session active `minutesAgo` before now, in folder `/P/<folder>`; `waiting` gives a "blocked" summary.
private func make(_ id: String, _ title: String, in folder: String, minutesAgo: Int, waiting: Bool = false) throws -> Session {
    let ms = Int((Date.now.timeIntervalSince1970 - Double(minutesAgo * 60)) * 1000)
    let summary = waiting ? #","postTurnSummary":{"status_category":"blocked"}"# : ""
    let json = #"{"sessionId":"\#(id)","title":"\#(title)","cwd":"/P/\#(folder)","lastActivityAt":\#(ms),"lastFocusedAt":\#(ms)\#(summary)}"#
    return try JSONDecoder().decode(Session.self, from: Data(json.utf8))
}

@MainActor
struct LauncherModelTests {
    let model: LauncherModel
    let opened: Box

    final class Box { var ids: [String] = [] }

    /// Projects: 0 Alpha (a1…a4), 1 Beta (b1, waiting). Session x1 is in no project.
    init() throws {
        let store = SessionStore(sessions: [ // newest first, as SessionStore keeps them
            try make("a1", "Alpha one", in: "alpha", minutesAgo: 1),
            try make("b1", "Beta one", in: "beta", minutesAgo: 2, waiting: true),
            try make("a2", "Alpha two", in: "alpha", minutesAgo: 3),
            try make("x1", "Loose", in: "loose", minutesAgo: 4),
            try make("a3", "Alpha three", in: "alpha", minutesAgo: 5),
            try make("a4", "Alpha four", in: "alpha", minutesAgo: 6),
        ])
        model = LauncherModel(store: store)
        model.loadProjects = {
            ([Project(name: "Alpha", folders: ["/P/alpha"]), Project(name: "Beta", folders: ["/P/beta"])], [])
        }
        let box = Box()
        opened = box
        model.onOpen = { box.ids.append($0.id) }
        model.prepareForShow()
    }

    private var rowIDs: [String] { model.rows.map(\.id) }

    @Test func topLevelShowsWaitingThenEachProjectsRecentSessions() {
        #expect(rowIDs == [
            "section:Ждут тебя", "session:b1",
            "group:0", "session:a1", "session:a2", "session:a3", // 3 per project; a4 hidden
            "group:1",                                            // b1 is already in "waiting"
            "group:2", "session:x1",                              // no project
        ])
        #expect(model.selectedID == "session:b1")
    }

    @Test func arrowsSkipSectionsAndStopAtEnds() {
        model.handle(.up)
        #expect(model.selectedID == "session:b1")
        model.handle(.down)
        #expect(model.selectedID == "group:0")
        for _ in 0..<20 { model.handle(.down) }
        #expect(model.selectedID == "session:x1")
    }

    @Test func enterOnProjectGoesInAndShowsAllItsSessions() {
        model.selectedID = "group:0"
        model.handle(.enter)
        #expect(model.currentGroup == 0)
        #expect(rowIDs == ["section:Alpha", "new:/P/alpha", "session:a1", "session:a2", "session:a3", "session:a4"])
        #expect(model.selectedID == "new:/P/alpha") // the common case: ⌥N, ↵ starts a session there
    }

    @Test func enterOnNewSessionOpensDraftInThatFolder() {
        var urls: [URL] = []
        model.onNewSession = { urls.append($0) }
        model.enter(0)
        model.handle(.enter)
        #expect(urls.map(\.absoluteString) == ["claude://code/new?folder=/P/alpha"])
    }

    @Test func newSessionTargetsComeFromEnvironmentsThenFoldersWithoutDuplicates() {
        model.loadProjects = {
            ([Project(name: "Acme", environments: ["api", "no-folder"], folders: ["/P/acme/api", "/P/acme/web"])],
             [ClaudeEnvironment(id: "1", name: "api", cwd: "/P/acme/api"), ClaudeEnvironment(id: "2", name: "no-folder", cwd: "")])
        }
        model.prepareForShow()
        #expect(model.newSessionTargets(0) == [
            .init(label: "api", folder: "/P/acme/api"),
            .init(label: "web", folder: "/P/acme/web"),
        ])
        #expect(model.newSessionTargets(1).isEmpty) // "no project" has nowhere to start
    }

    @Test func newSessionURLEncodesTheFolder() {
        let url = LauncherModel.newSessionURL(folder: "/Users/me/My Проект & co")
        let folder = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "folder" }?.value
        #expect(folder == "/Users/me/My Проект & co")
        #expect(url.absoluteString.hasPrefix("claude://code/new?folder="))
        #expect(LauncherModel.newSessionURL(folder: "/P/C++").absoluteString == "claude://code/new?folder=/P/C%2B%2B")
    }

    @Test func rightOnSessionGoesIntoItsProject() {
        model.selectedID = "session:b1"
        model.handle(.right)
        #expect(model.currentGroup == 1)
    }

    @Test func leftAndEscapeGoBackWithProjectSelected() {
        model.enter(1)
        #expect(model.handle(.left))
        #expect(model.currentGroup == nil)
        #expect(model.selectedID == "group:1")

        model.enter(0)
        #expect(model.handle(.escape))
        #expect(model.currentGroup == nil)
        #expect(!model.handle(.escape)) // top level, empty search: the window closes
    }

    @Test func arrowsSideways_belongToTextWhileTyping() {
        model.query = "alpha"
        #expect(!model.handle(.right))
        #expect(!model.handle(.left))
        #expect(model.currentGroup == nil)
    }

    @Test func optionDigitEntersProjectByNumber() {
        model.handle(.optionDigit(2))
        #expect(model.currentGroup == 1)
        model.handle(.optionDigit(9)) // no such project
        #expect(model.currentGroup == 1)
    }

    @Test func commandDigitCountsSessionsOnly() {
        model.handle(.commandDigit(2)) // b1, a1: the 2nd session row
        #expect(opened.ids == ["a1"])
    }

    @Test func searchIsFlatAndScopedToCurrentProject() {
        model.query = "one"
        #expect(rowIDs == ["section:Найдено", "session:a1", "session:b1"])
        model.query = ""
        model.enter(0)
        model.query = "one"
        #expect(rowIDs == ["section:Найдено", "session:a1"])
    }

    @Test func escapeClearsSearchFirst() {
        model.enter(0)
        model.query = "two"
        #expect(model.handle(.escape))
        #expect(model.query == "")
        #expect(model.currentGroup == 0)
    }

    @Test func commandCommaOpensSettings() {
        var opened = false
        model.onOpenSettings = { opened = true }
        #expect(model.handle(.settings))
        #expect(opened)
    }

    @Test func groupInfoCounts() {
        let beta = model.info(1)
        #expect(beta.name == "Beta")
        #expect(beta.total == 1)
        #expect(beta.waiting == 1)
    }
}

@MainActor
struct WaitingCountTests {
    @Test func countsLiveSessionsThatNeedYou() throws {
        let ms = Int(Date.now.timeIntervalSince1970 * 1000)
        func decode(_ json: String) throws -> Session { try JSONDecoder().decode(Session.self, from: Data(json.utf8)) }
        let store = SessionStore(sessions: [
            try make("w", "Waiting", in: "p", minutesAgo: 1, waiting: true),
            try make("s", "Sleeping", in: "p", minutesAgo: 2),
            try decode(#"{"sessionId":"f","error":"limit","lastActivityAt":\#(ms)}"#),
            try decode(#"{"sessionId":"a","isArchived":true,"lastActivityAt":\#(ms),"postTurnSummary":{"status_category":"blocked"}}"#),
        ])
        #expect(store.waiting.map(\.id) == ["w", "f"])
    }
}
