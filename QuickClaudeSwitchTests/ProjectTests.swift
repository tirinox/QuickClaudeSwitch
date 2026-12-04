import Foundation
import Testing
@testable import QuickClaudeSwitch

private func session(cwd: String, origin: String? = nil, env: String? = nil) throws -> Session {
    var fields = [#""sessionId":"local_x""#, #""cwd":"\#(cwd)""#]
    if let origin { fields.append(#""originCwd":"\#(origin)""#) }
    if let env { fields.append(#""startedFromEnvironmentId":"\#(env)""#) }
    return try JSONDecoder().decode(Session.self, from: Data(("{" + fields.joined(separator: ",") + "}").utf8))
}

struct ProjectMatcherTests {
    let environments = [
        ClaudeEnvironment(id: "e-back", name: "acme-api", cwd: "/P/acme/acme-api"),
        ClaudeEnvironment(id: "e-client", name: "acme-app", cwd: "/P/acme/acme-app"),
        ClaudeEnvironment(id: "e-word", name: "word_game", cwd: "/P/word_game"),
        ClaudeEnvironment(id: "e-php", name: "legacy_php", cwd: "/P/word_game/apps/legacy_php"),
    ]

    var matcher: ProjectMatcher {
        ProjectMatcher(projects: [
            Project(name: "Acme", environments: ["acme-api", "e-client"], folders: ["/P/acme/"]),
            Project(name: "WordGame", environments: ["word_game"]),
            Project(name: "PHP", environments: ["legacy_php"]),
        ], environments: environments)
    }

    @Test func environmentIdWins() throws {
        #expect(matcher.project(for: try session(cwd: "/elsewhere", env: "e-back")) == 0)
    }

    @Test func environmentReferencedByIdOrName() throws {
        #expect(matcher.project(for: try session(cwd: "/x", env: "e-client")) == 0)
    }

    @Test func oldSessionWithoutEnvironmentMatchesByEnvironmentFolder() throws {
        #expect(matcher.project(for: try session(cwd: "/P/word_game/src")) == 1)
    }

    @Test func deepestFolderWins() throws {
        #expect(matcher.project(for: try session(cwd: "/P/word_game/apps/legacy_php/lib")) == 2)
    }

    @Test func extraFolderCatchesOtherSubfolders() throws {
        #expect(matcher.project(for: try session(cwd: "/P/acme/acme-web")) == 0)
    }

    @Test func folderMatchStopsAtPathComponent() throws {
        #expect(matcher.project(for: try session(cwd: "/P/word_game_old")) == nil)
    }

    @Test func worktreeMatchesByOriginFolder() throws {
        #expect(matcher.project(for: try session(cwd: "/tmp/worktrees/abc", origin: "/P/word_game")) == 1)
    }
}

struct ProjectConfigTests {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    var file: URL { dir.appending(path: "sub/projects.json") }

    @Test func missingFileIsSeededWithOneProjectPerEnvironment() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let envs = [ClaudeEnvironment(id: "1", name: "a", cwd: "/a"), ClaudeEnvironment(id: "2", name: "b", cwd: "/b")]
        let projects = ProjectConfig.load(from: file, environments: envs)
        #expect(projects.map(\.name) == ["a", "b"])
        #expect(ProjectConfig.load(from: file, environments: []) == projects) // written to disk
    }

    @Test func optionalKeysMayBeOmitted() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"[{"name":"Only name"}]"#.utf8).write(to: file)
        #expect(ProjectConfig.load(from: file, environments: []) == [Project(name: "Only name")])
    }

    @Test func brokenFileGivesNoProjectsAndStaysUntouched() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("[{oops".utf8).write(to: file)
        #expect(ProjectConfig.load(from: file, environments: [ClaudeEnvironment(id: "1", name: "a", cwd: "/a")]).isEmpty)
        #expect(try String(contentsOf: file, encoding: .utf8) == "[{oops")
    }
}

struct EnvironmentTests {
    @Test func readsPresetsOfAllAccounts() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"""
            {"byAccount":{
              "acc1":{"presets":[{"id":"1","name":"acme-api","target":{"kind":"local","cwd":"/P/zn"}},{"name":"no id"}]},
              "acc2":{"presets":[{"id":"2","name":"empty","target":{"kind":"local","cwd":""}}]}
            }}
            """#.utf8).write(to: url)
        let envs = ClaudeEnvironment.load(from: url).sorted { $0.id < $1.id }
        #expect(envs == [
            ClaudeEnvironment(id: "1", name: "acme-api", cwd: "/P/zn"),
            ClaudeEnvironment(id: "2", name: "empty", cwd: ""),
        ])
    }
}

struct ProjectEditingTests {
    let back = ClaudeEnvironment(id: "e1", name: "acme-api", cwd: "/P/zn")
    let client = ClaudeEnvironment(id: "e2", name: "acme-app", cwd: "/P/client")
    let loose = ClaudeEnvironment(id: "e3", name: "loose", cwd: "/P/loose")

    var projects: [Project] {
        [Project(name: "A", environments: ["acme-api"]), Project(name: "B", environments: ["e2"])]
    }

    @Test func ownerFindsByNameOrId() {
        #expect(projects.owner(of: back) == 0)
        #expect(projects.owner(of: client) == 1)
        #expect(projects.owner(of: loose) == nil)
    }

    @Test func assigningMovesEnvironmentOutOfOtherProject() {
        var list = projects
        list.assign(client, to: 0)
        #expect(list[0].environments == ["acme-api", "acme-app"])
        #expect(list[1].environments == [])
    }

    @Test func unassignRemovesEveryReference() {
        var list = projects
        list[1].environments.append("acme-api")
        list.unassign(back)
        #expect(list.owner(of: back) == nil)
    }

    @Test func unassignedListsOnlyLooseEnvironments() {
        #expect(projects.unassigned([back, client, loose]) == [loose])
    }

    @Test func saveThenLoadRoundTrips() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "/projects.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let list = [Project(name: "Z", environments: ["a"], folders: ["~/Projects/Z"])]
        try ProjectConfig.save(list, to: file)
        #expect(try ProjectConfig.loadForEditing(from: file, environments: []) == list)
        #expect(try String(contentsOf: file, encoding: .utf8).contains("~/Projects/Z")) // slashes unescaped
    }

    @Test func brokenFileThrowsForEditing() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("{".utf8).write(to: file)
        #expect(throws: (any Error).self) { try ProjectConfig.loadForEditing(from: file, environments: []) }
    }
}
