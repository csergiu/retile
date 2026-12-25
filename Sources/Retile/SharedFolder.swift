import Foundation
import TileCore

/// The folder of plain files that agents, and you, can edit while Retile runs.
/// Files are read as soon as they change. A file with a mistake is left alone and explained in error.txt.
final class SharedFolder {
    enum File: String, CaseIterable { case config = "config.json", workspaces = "workspaces.json", layout = "layout.json" }

    let url: URL
    /// Applies a changed file. Throwing means it was not applied.
    var onEdit: (File, Data) throws -> Void = { _, _ in }
    var onErrors: ([File: String]) -> Void = { _ in }

    /// What each file held when Retile last read or wrote it.
    private var seen: [File: Data] = [:]
    private var errors: [File: String] = [:]
    private var stream: FSEventStreamRef?

    init() throws {
        var folder = URL.homeDirectory.appending(path: ".config/retile")
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["RETILE_DATA"] { folder = URL(filePath: path) }
        #endif
        url = folder
        // Window titles can be private, so only this user gets in.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        try Data(agentInstructions.utf8).write(to: url.appending(path: "AGENTS.md"), options: .atomic)
        seen[.layout] = read(.layout) // left over from last time, so not an edit
    }

    private func path(_ file: File) -> URL { url.appending(path: file.rawValue).resolvingSymlinksInPath() }

    func read(_ file: File) -> Data? { try? Data(contentsOf: path(file)) }

    /// Starts applying files, beginning with what is there now.
    func start() {
        check()
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            Unmanaged<SharedFolder>.fromOpaque(info!).takeUnretainedValue().check()
        }
        let folders = Set([url.path] + File.allCases.map { path($0).deletingLastPathComponent().path })
        guard let stream = FSEventStreamCreate(nil, callback, &context, Array(folders) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.15,
                                               FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    /// Applies any file that isn't as Retile left it.
    private func check() { File.allCases.forEach(check) }

    private func check(_ file: File) {
        guard let data = read(file), data != seen[file] else { return }
        seen[file] = data
        do {
            try onEdit(file, data)
            report(nil, for: file)
        } catch {
            report(FileError.describe(error), for: file)
        }
    }

    /// Writes a file, taking in any edit that arrived first. Refuses to replace one that still has a mistake in it.
    func write<T: Encodable>(_ value: @autoclosure () -> T, to file: File) throws {
        check(file)
        if let error = errors[file] { throw FileError("\(file.rawValue) has a mistake that needs fixing first. \(error)") }
        let data = try readableJSON(value())
        guard data != read(file) else { return }
        seen[file] = data
        try data.write(to: path(file), options: .atomic)
    }

    /// Forgets a mistake so the file can be written again.
    func discardError(in file: File) { report(nil, for: file) }

    func remove(_ file: File) { try? FileManager.default.removeItem(at: path(file)) }

    private func report(_ message: String?, for file: File) {
        guard errors[file] != message else { return }
        errors[file] = message
        let note = url.appending(path: "error.txt")
        if errors.isEmpty {
            try? FileManager.default.removeItem(at: note)
        } else {
            let text = errors.map { "\($0.key.rawValue): \($0.value)\n" }.sorted().joined()
            try? Data(text.utf8).write(to: note, options: .atomic)
        }
        onErrors(errors)
    }
}

enum Defaults {
    static let shared: UserDefaults = {
        #if DEBUG
        if let suite = ProcessInfo.processInfo.environment["RETILE_DEFAULTS"] { return UserDefaults(suiteName: suite)! }
        #endif
        return .standard
    }()
}
