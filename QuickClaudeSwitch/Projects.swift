import Foundation

/// An environment (preset) of the Claude desktop app: a named folder sessions are started in.
struct ClaudeEnvironment: Hashable, Sendable {
    let id: String
    let name: String
    let cwd: String

    static let presetsURL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Claude/ccd-session-presets.json")

    /// `byAccount.<account>.presets[]` of the app's presets file; anything unreadable is skipped.
    static func load(from url: URL = presetsURL) -> [ClaudeEnvironment] {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accounts = root["byAccount"] as? [String: Any]
        else { return [] }
        return accounts.values.flatMap { account -> [ClaudeEnvironment] in
            let presets = (account as? [String: Any])?["presets"] as? [[String: Any]] ?? []
            return presets.compactMap { preset in
                guard let id = preset["id"] as? String, let name = preset["name"] as? String else { return nil }
                let cwd = (preset["target"] as? [String: Any])?["cwd"] as? String ?? ""
                return ClaudeEnvironment(id: id, name: name, cwd: cwd)
            }
        }
    }
}

/// A user-defined group of environments and folders. Its place in the list is its ⌥ number.
struct Project: Codable, Hashable, Sendable {
    var name: String
    /// ClaudeEnvironment names or ids.
    var environments: [String] = []
    /// Extra folders, for sessions started outside any environment. `~` is allowed.
    var folders: [String] = []

    init(name: String, environments: [String] = [], folders: [String] = []) {
        self.name = name
        self.environments = environments
        self.folders = folders
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        environments = try c.decodeIfPresent([String].self, forKey: .environments) ?? []
        folders = try c.decodeIfPresent([String].self, forKey: .folders) ?? []
    }
}

/// `~/.config/QuickClaudeSwitch/projects.json`: edited in Settings › Projects or by hand.
enum ProjectConfig {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".config/QuickClaudeSwitch/projects.json")

    /// For the launcher: a broken file means no projects, never a crash.
    static func load(from url: URL = url, environments: [ClaudeEnvironment]) -> [Project] {
        (try? loadForEditing(from: url, environments: environments)) ?? []
    }

    /// Missing file: written with one project per environment, for the user to merge.
    /// Unreadable file: throws and leaves it alone, so a typo never costs the user their config.
    static func loadForEditing(from url: URL = url, environments: [ClaudeEnvironment]) throws -> [Project] {
        if let data = try? Data(contentsOf: url) {
            return try JSONDecoder().decode([Project].self, from: data)
        }
        let seed = environments.map { Project(name: $0.name, environments: [$0.name]) }
        try? save(seed, to: url)
        return seed
    }

    static func save(_ projects: [Project], to url: URL = url) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(projects).write(to: url, options: .atomic)
    }
}

/// Editing a project list: an environment belongs to at most one project.
extension [Project] {
    /// The project that lists `env`, by name or id.
    func owner(of env: ClaudeEnvironment) -> Int? {
        firstIndex { $0.environments.contains(env.name) || $0.environments.contains(env.id) }
    }

    mutating func assign(_ env: ClaudeEnvironment, to project: Int) {
        unassign(env)
        self[project].environments.append(env.name)
    }

    mutating func unassign(_ env: ClaudeEnvironment) {
        for index in indices {
            self[index].environments.removeAll { $0 == env.name || $0 == env.id }
        }
    }

    func unassigned(_ environments: [ClaudeEnvironment]) -> [ClaudeEnvironment] {
        environments.filter { owner(of: $0) == nil }
    }
}

/// Which project a session belongs to: by its environment, else by the deepest folder that holds its cwd.
struct ProjectMatcher: Sendable {
    private var projectByEnvironmentID: [String: Int] = [:]
    /// (folder, project), deepest first.
    private var folders: [(path: String, project: Int)] = []

    init(projects: [Project], environments: [ClaudeEnvironment]) {
        for (index, project) in projects.enumerated() {
            for ref in project.environments {
                for env in environments where env.name == ref || env.id == ref {
                    if projectByEnvironmentID[env.id] == nil { projectByEnvironmentID[env.id] = index }
                    // Older sessions carry no environment id: the environment's folder catches them.
                    if !env.cwd.isEmpty { folders.append((Self.normalize(env.cwd), index)) }
                }
            }
            for folder in project.folders {
                folders.append((Self.normalize((folder as NSString).expandingTildeInPath), index))
            }
        }
        // Deepest first; the sort is stable, so on a tie the earlier project wins.
        folders.sort { $0.path.count > $1.path.count }
    }

    func project(for session: Session) -> Int? {
        if let env = session.environmentId, let index = projectByEnvironmentID[env] { return index }
        return [session.cwd, session.originCwd].compactMap { $0 }.lazy.compactMap(project(forFolder:)).first
    }

    func project(forFolder folder: String) -> Int? {
        guard !folder.isEmpty else { return nil }
        let path = Self.normalize(folder)
        return folders.first { path == $0.path || path.hasPrefix($0.path + "/") }?.project
    }

    private static func normalize(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
