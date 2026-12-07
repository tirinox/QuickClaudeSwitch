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

    @Test func topLevelShowsRecentThenProjectsWithEachSessionOnce() {
        #expect(rowIDs == [
            "section:Недавние", "session:a1", "session:b1", "session:a2", "session:x1", "session:a3",
            "group:0", "session:a4", // only what "recent" didn't show
            "group:1",               // b1 is already in "recent"
            "group:2",               // no project: kept, its session is in "recent"
        ])
        #expect(model.selectedID == "session:b1") // still the first waiting one
    }

    @Test func waitingSessionOutsideRecentGetsItsOwnSection() throws {
        var sessions = try (1...5).map { try make("r\($0)", "Recent \($0)", in: "alpha", minutesAgo: $0) }
        sessions.append(try make("w", "Old question", in: "beta", minutesAgo: 60, waiting: true))
        let model = LauncherModel(store: SessionStore(sessions: sessions))
        model.loadProjects = { ([Project(name: "Alpha", folders: ["/P/alpha"])], []) }
        model.prepareForShow()
        let ids = model.rows.map(\.id)
        #expect(Array(ids.prefix(9)) == [
            "section:Недавние", "session:r1", "session:r2", "session:r3", "session:r4", "session:r5",
            "section:Ждут тебя", "session:w", "group:0",
        ])
        #expect(model.selectedID == "session:w")
    }

    @Test func arrowsSkipSectionsAndStopAtEnds() {
        model.handle(.up)
        model.handle(.up)
        #expect(model.selectedID == "session:a1")
        for _ in 0..<5 { model.handle(.down) }
        #expect(model.selectedID == "group:0") // the section title in between is skipped
        for _ in 0..<20 { model.handle(.down) }
        #expect(model.selectedID == "group:2")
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
        model.handle(.commandDigit(2)) // a1, b1: the 2nd session row
        #expect(opened.ids == ["b1"])
    }

    @Test func searchIsFlatAndScopedToCurrentProject() {
        model.query = "one"
        #expect(rowIDs == ["section:Найдено", "session:a1", "session:b1"])
        model.query = ""
        model.enter(0)
        model.query = "one"
        #expect(rowIDs == ["section:Найдено", "session:a1"])
    }

    @Test func searchOffersNewSessionInMatchingFolderFirst() throws {
        let model = LauncherModel(store: SessionStore(sessions: [
            try make("w", "Old work", in: "web-site", minutesAgo: 1),
            try make("g", "Gone", in: "deleted-site", minutesAgo: 2),
        ]))
        model.loadProjects = {
            ([Project(name: "Alpha", folders: ["/P/alpha"])], [ClaudeEnvironment(id: "1", name: "site-api", cwd: "/P/api")])
        }
        model.folderExists = { $0 != "/P/deleted-site" }
        model.prepareForShow()
        model.query = "SITE"
        #expect(model.rows.map(\.id) == ["new:/P/api", "new:/P/web-site", "section:Найдено", "session:w", "session:g"]) // deleted folder: no new session
        #expect(model.selectedID == "new:/P/api")
        model.query = ""
        model.enter(0)
        model.query = "site"
        #expect(model.rows.map(\.id) == ["section:Найдено"]) // inside Alpha: only Alpha's folders
    }

    @Test func searchTypedOnRussianLayoutFindsEnglish() throws {
        #expect(LauncherModel.qwerty("Ыгзук ыуыышщт") == "super session")
        let model = LauncherModel(store: SessionStore(sessions: [
            try make("e", "Super session", in: "web", minutesAgo: 1),
            try make("r", "Привет мир", in: "web", minutesAgo: 2),
        ]))
        model.query = "ыгзук" // "super" on the Russian layout
        #expect(model.rows.map(\.id).contains("session:e"))
        model.query = "привет" // real Russian still matches as typed
        #expect(model.rows.map(\.id).contains("session:r"))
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
