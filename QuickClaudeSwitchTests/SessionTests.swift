import Foundation
import Testing
@testable import QuickClaudeSwitch

private func session(_ json: String) throws -> Session {
    try JSONDecoder().decode(Session.self, from: Data(json.utf8))
}

/// Minimal session JSON; `extra` is spliced in as more top-level fields.
private func json(_ extra: String = "") -> String {
    #"{"sessionId":"local_1","title":"T","cwd":"/p/app","createdAt":1000,"lastActivityAt":5000,"lastFocusedAt":6000"#
        + (extra.isEmpty ? "" : "," + extra) + "}"
}

struct SessionDecodingTests {
    @Test func readsKnownFieldsAndIgnoresUnknownOnes() throws {
        let s = try session(json(#"""
            "cliSessionId":"c1","completedTurns":3,"branch":"dev","previousTitles":["Old"],
            "startedFromEnvironmentId":"env1","somethingNew":{"x":[1,2]},
            "postTurnSummary":{"status_category":"completed","status_detail":"Done it","needs_action":""}
            """#))
        #expect(s.id == "local_1")
        #expect(s.cliSessionId == "c1")
        #expect(s.turns == 3)
        #expect(s.branch == "dev")
        #expect(s.environmentId == "env1")
        #expect(s.lastActivityAt == Date(timeIntervalSince1970: 5))
        #expect(s.subtitle == "Done it")
        #expect(s.searchText.contains("Old"))
        #expect(s.url.absoluteString == "claude://claude.ai/epitaxy/local_1")
    }

    @Test func fieldOfUnexpectedTypeIsDroppedAlone() throws {
        let s = try session(json(#""branch":42,"completedTurns":"many","startedFromEnvironmentId":null"#))
        #expect(s.branch == nil)
        #expect(s.turns == 0)
        #expect(s.title == "T")
    }

    @Test func missingSessionIdIsRejected() {
        #expect(throws: (any Error).self) { try session(#"{"title":"T"}"#) }
    }
}

struct SessionStatusTests {
    /// 10 s after the fixtures' activity (5 s since epoch): fresh.
    let now = Date(timeIntervalSince1970: 15)

    @Test(arguments: [
        (#""postTurnSummary":{"status_category":"blocked"}"#, Session.Status.waiting),
        (#""postTurnSummary":{"status_category":"completed","needs_action":"Сделать?"}"#, .waiting),
        (#""turnOpenAt":7000,"postTurnSummary":{"status_category":"blocked"}"#, .working),
        (#""error":"You've hit your session limit""#, .failed),
        (#""postTurnSummary":{"status_category":"completed","needs_action":""}"#, .sleeping),
    ])
    func status(extra: String, expected: Session.Status) throws {
        #expect(try session(json(extra)).status(now: now) == expected)
    }

    @Test func activityAfterLastFocusIsUnread() throws {
        let s = try session(#"{"sessionId":"local_2","lastActivityAt":5000,"lastFocusedAt":4000}"#)
        #expect(s.status(now: now) == .unread)
    }

    @Test func neverFocusedSessionIsUnread() throws {
        let s = try session(#"{"sessionId":"local_2","lastActivityAt":5000}"#)
        #expect(s.status(now: now) == .unread)
    }

    @Test func waitingAndUnreadGoToSleepAfterFiveDays() throws {
        let waiting = try session(json(#""postTurnSummary":{"status_category":"blocked"}"#))
        let unread = try session(#"{"sessionId":"local_2","lastActivityAt":5000}"#)
        let activity = Date(timeIntervalSince1970: 5)
        let almost = activity + Session.staleAfter
        let past = almost + 1
        #expect(waiting.status(now: almost) == .waiting)
        #expect(waiting.status(now: past) == .sleeping)
        #expect(unread.status(now: almost) == .unread)
        #expect(unread.status(now: past) == .sleeping)
    }

    @Test func oldWorkingAndFailedStayVisible() throws {
        let past = Date(timeIntervalSince1970: 5) + Session.staleAfter + 1
        #expect(try session(json(#""turnOpenAt":7000"#)).status(now: past) == .working)
        #expect(try session(json(#""error":"limit""#)).status(now: past) == .failed)
    }
}

struct SessionLoaderTests {
    @Test func loadsOnlySessionFilesAndReusesCache() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let dir = root.appending(path: "acc/org")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data(json().utf8).write(to: dir.appending(path: "local_1.json"))
        try Data(#"{"sessionId":"local_3","lastActivityAt":9000}"#.utf8).write(to: dir.appending(path: "local_3.json"))
        try Data("not json".utf8).write(to: dir.appending(path: "local_broken.json"))
        try Data("[1,2]".utf8).write(to: dir.appending(path: "account-plugins-sent.json"))

        let first = SessionLoader.load(root: root, cache: [:])
        #expect(first.sessions.map(\.id) == ["local_3", "local_1"]) // newest first

        let second = SessionLoader.load(root: root, cache: first.cache)
        #expect(second.sessions == first.sessions)

        try Data(json(#""title":"Renamed""#).replacingOccurrences(of: #""title":"T","#, with: "").utf8)
            .write(to: dir.appending(path: "local_1.json"))
        let third = SessionLoader.load(root: root, cache: second.cache)
        #expect(third.sessions.first { $0.id == "local_1" }?.title == "Renamed")
    }
}

struct AgeLabelTests {
    @Test func labels() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(ageLabel(now, now: now) == "сейчас")
        #expect(ageLabel(now - 12 * 60, now: now) == "12 мин")
        #expect(ageLabel(now - 3 * 3600, now: now) == "3 ч")
        #expect(ageLabel(now - 2 * 86400, now: now) == "2 д")
        #expect(ageLabel(now - 15 * 86400, now: now) == "2 нед")
    }
}
