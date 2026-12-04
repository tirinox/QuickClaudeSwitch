import CoreServices
import Foundation
import Observation

/// All sessions of the Claude desktop app, newest first, kept current by watching the folder.
@MainActor
@Observable
final class SessionStore {
    static let shared = SessionStore()

    nonisolated static let defaultRoot = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Claude/claude-code-sessions")

    /// With hook states applied.
    private(set) var sessions: [Session]

    /// "Ждут тебя": live sessions that need you, newest first.
    var waiting: [Session] {
        sessions.filter { !$0.isArchived && $0.needsYou }
    }

    @ObservationIgnored private var loaded: [Session]
    @ObservationIgnored private var hookStates: [String: HookState] = [:]
    @ObservationIgnored private var cache: [URL: SessionLoader.Entry] = [:]
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var hookWatcher: DirectoryWatcher?
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var needsAnotherLoad = false

    init(sessions: [Session] = []) {
        self.sessions = sessions
        self.loaded = sessions
    }

    func start(root: URL = defaultRoot, hooks: URL = HookState.directory) {
        watcher = DirectoryWatcher(url: root) { [weak self] in self?.reload(root: root) }
        reload(root: root)
        // The folder must exist for FSEvents to report files the hook writes into it later.
        try? FileManager.default.createDirectory(at: hooks, withIntermediateDirectories: true)
        hookWatcher = DirectoryWatcher(url: hooks) { [weak self] in self?.reloadHooks(from: hooks) }
        reloadHooks(from: hooks)
    }

    /// A handful of tiny files: read on the main thread.
    func reloadHooks(from directory: URL = HookState.directory) {
        hookStates = HookState.loadAll(from: directory)
        merge()
    }

    private func merge() {
        sessions = loaded.map { session in
            var session = session
            session.hook = session.cliSessionId.flatMap { hookStates[$0] }
            return session
        }
    }

    func reload(root: URL = defaultRoot) {
        guard !isLoading else { needsAnotherLoad = true; return }
        isLoading = true
        let cache = self.cache
        Task.detached(priority: .userInitiated) {
            let result = SessionLoader.load(root: root, cache: cache)
            await self.apply(result, root: root)
        }
    }

    private func apply(_ result: SessionLoader.Result, root: URL) {
        cache = result.cache
        loaded = result.sessions
        merge()
        isLoading = false
        if needsAnotherLoad {
            needsAnotherLoad = false
            reload(root: root)
        }
    }
}

/// Reads session files, re-decoding only those whose modification date or size changed.
enum SessionLoader {
    struct Entry: Sendable {
        let modified: Date
        let size: Int
        let session: Session?
    }

    struct Result: Sendable {
        let sessions: [Session]
        let cache: [URL: Entry]
    }

    static func load(root: URL, cache: [URL: Entry]) -> Result {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else {
            return Result(sessions: [], cache: [:])
        }
        var next: [URL: Entry] = [:]
        for case let url as URL in files
        where url.lastPathComponent.hasPrefix("local_") && url.pathExtension == "json" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let modified = values?.contentModificationDate ?? .distantPast
            let size = values?.fileSize ?? 0
            if let old = cache[url], old.modified == modified, old.size == size {
                next[url] = old
                continue
            }
            let session = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
            next[url] = Entry(modified: modified, size: size, session: session)
        }
        let sessions = next.values.compactMap(\.session).sorted { $0.lastActivityAt > $1.lastActivityAt }
        return Result(sessions: sessions, cache: next)
    }
}

/// FSEvents on a folder tree; calls back on the main queue, at most every 0.3 s.
@MainActor
final class DirectoryWatcher {
    private nonisolated(unsafe) var stream: FSEventStreamRef?
    private let onChange: @MainActor () -> Void

    init(url: URL, onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.onChange() }
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
