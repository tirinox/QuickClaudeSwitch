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
        Environment(id: "e-back", name: "acme-api", cwd: "/P/acme/acme-api"),
        Environment(id: "e-client", name: "acme-app", cwd: "/P/acme/acme-app"),
        Environment(id: "e-word", name: "word_game", cwd: "/P/word_game"),
        Environment(id: "e-php", name: "legacy_php", cwd: "/P/word_game/apps/legacy_php"),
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
        let envs = [Environment(id: "1", name: "a", cwd: "/a"), Environment(id: "2", name: "b", cwd: "/b")]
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
        #expect(ProjectConfig.load(from: file, environments: [Environment(id: "1", name: "a", cwd: "/a")]).isEmpty)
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
        let envs = Environment.load(from: url).sorted { $0.id < $1.id }
        #expect(envs == [
            Environment(id: "1", name: "acme-api", cwd: "/P/zn"),
            Environment(id: "2", name: "empty", cwd: ""),
        ])
    }
}
