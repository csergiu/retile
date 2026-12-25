import CoreGraphics
import Foundation

public struct SavedWindow: Equatable {
    /// Refers to this window from the tree.
    public var id: Int
    public var bundleID: String
    public var appName: String
    public var title: String
    /// Fractions of the display's usable area, so a layout survives a resolution change.
    public var frame: CGRect

    public init(id: Int, bundleID: String, appName: String, title: String, frame: CGRect) {
        self.id = id; self.bundleID = bundleID; self.appName = appName; self.title = title; self.frame = frame
    }
}

public struct SavedDisplay: Equatable {
    public var displayID: String
    public var windows: [SavedWindow]
    /// Tile order, by window id.
    public var tree: Node<Int>?

    public init(displayID: String, windows: [SavedWindow], tree: Node<Int>?) {
        self.displayID = displayID; self.windows = windows; self.tree = tree
    }
}

/// Names are unique, ignoring case.
public struct Workspace: Codable, Equatable, Identifiable {
    public var name: String
    public var displays: [SavedDisplay]
    public var id: String { name.lowercased() }

    public init(name: String, displays: [SavedDisplay]) { self.name = name; self.displays = displays }
}

public struct Candidate<ID: Hashable> {
    public let id: ID
    public let bundleID: String
    public let title: String
    public init(id: ID, bundleID: String, title: String) { self.id = id; self.bundleID = bundleID; self.title = title }
}

/// Pairs saved windows with open ones: same app and title first, then any window of the same app.
/// Returns saved index → window ID.
public func matchWindows<ID>(_ saved: [Int: SavedWindow], to open: [Candidate<ID>]) -> [Int: ID] {
    var free = open, result: [Int: ID] = [:]
    for exact in [true, false] {
        for index in saved.keys.sorted() where result[index] == nil {
            let window = saved[index]!
            if let i = free.firstIndex(where: { $0.bundleID == window.bundleID && (!exact || $0.title == window.title) }) {
                result[index] = free.remove(at: i).id
            }
        }
    }
    return result
}
