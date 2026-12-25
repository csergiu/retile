import Foundation
import TileCore

/// Saved workspaces, kept as readable JSON in Application Support.
final class WorkspaceStore {
    private(set) var workspaces: [Workspace] = []
    private let file: URL

    init() throws {
        var folder = URL.applicationSupportDirectory.appending(path: "Retile")
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["RETILE_DATA"] { folder = URL(filePath: path) }
        #endif
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appending(path: "workspaces.json")
        if FileManager.default.fileExists(atPath: file.path) {
            workspaces = try JSONDecoder().decode([Workspace].self, from: Data(contentsOf: file))
        }
    }

    func named(_ name: String) -> Workspace? {
        workspaces.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    /// Adds a workspace, or replaces the one with the same ID.
    func save(_ workspace: Workspace) throws {
        var next = workspaces
        if let i = next.firstIndex(where: { $0.id == workspace.id }) { next[i] = workspace } else { next.append(workspace) }
        try write(next)
    }

    func delete(_ workspace: Workspace) throws {
        try write(workspaces.filter { $0.id != workspace.id })
    }

    private func write(_ next: [Workspace]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(next).write(to: file, options: .atomic)
        workspaces = next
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
