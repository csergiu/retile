import CoreGraphics
import Foundation

// The formats of the files Retile shares with agents. They are written by hand rather than
// synthesized so the JSON stays small and obvious, and so mistakes come back as plain sentences.

/// A mistake in a file, worded for whoever is editing it.
public struct FileError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }

    /// Turns any decoding failure into a sentence that says where to look.
    public static func describe(_ error: Error) -> String {
        func place(_ path: [CodingKey]) -> String {
            path.isEmpty ? "" : " at " + path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".").replacingOccurrences(of: ".[", with: "[")
        }
        func plain(_ type: Any.Type) -> String {
            switch type {
            case is String.Type: return "text"
            case is Bool.Type: return "true or false"
            case is Int.Type: return "a whole number"
            case is Double.Type, is CGFloat.Type: return "a number"
            default: return "\(type)".hasPrefix("Array") ? "a list [ ]" : "an object { }"
            }
        }
        switch error {
        case let error as FileError: return error.message
        case DecodingError.keyNotFound(let key, let context): return "\"\(key.stringValue)\" is missing\(place(context.codingPath))."
        case DecodingError.typeMismatch(let type, let context): return "Expected \(plain(type))\(place(context.codingPath))."
        case DecodingError.valueNotFound(let type, let context): return "Expected \(plain(type)) but found null\(place(context.codingPath))."
        case DecodingError.dataCorrupted(let context):
            let detail = (context.underlyingError as NSError?)?.userInfo["NSDebugDescription"] as? String
            return "\(detail ?? context.debugDescription)\(place(context.codingPath))"
        default: return error.localizedDescription
        }
    }
}

struct AnyKey: CodingKey {
    var stringValue: String, intValue: Int?
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

extension Decoder {
    /// Catches typos, which would otherwise be ignored without a word.
    func allowOnly<K: CodingKey & CaseIterable>(_ keys: K.Type, and more: [String] = [], ignoring old: [String] = []) throws {
        let known = keys.allCases.map(\.stringValue) + more
        if let stray = try container(keyedBy: AnyKey.self).allKeys.first(where: { !(known + old).contains($0.stringValue) }) {
            throw FileError("\"\(stray.stringValue)\" isn't a setting here. Use \(known.sorted().joined(separator: ", ")).")
        }
    }
}

// MARK: Tree

/// A tile is a window's id. A split is a pair: [1, [2, 3]].
extension Node: Codable {
    public init(from decoder: Decoder) throws {
        if var pair = try? decoder.unkeyedContainer() {
            guard pair.count == 2 else {
                throw FileError("Each split in a tree needs exactly two parts, like [1, [2, 3]]. This one has \(pair.count ?? 0).")
            }
            self = .split(try pair.decode(Node.self), try pair.decode(Node.self))
        } else {
            self = .leaf(try decoder.singleValueContainer().decode(ID.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .leaf(let id):
            var value = encoder.singleValueContainer()
            try value.encode(id)
        case .split(let a, let b):
            var pair = encoder.unkeyedContainer()
            try pair.encode(a)
            try pair.encode(b)
        }
    }
}

// MARK: Windows

extension SavedWindow: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case id, bundleID, appName, title, frame }
    enum FrameKeys: String, CodingKey, CaseIterable { case x, y, width, height }

    public init(from decoder: Decoder) throws {
        try decoder.allowOnly(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.contains(.frame) else { throw DecodingError.keyNotFound(CodingKeys.frame, .init(codingPath: decoder.codingPath, debugDescription: "")) }
        try c.superDecoder(forKey: .frame).allowOnly(FrameKeys.self)
        let f = try c.nestedContainer(keyedBy: FrameKeys.self, forKey: .frame)
        let bundleID = try c.decode(String.self, forKey: .bundleID)
        let frame = CGRect(x: try f.decode(Double.self, forKey: .x), y: try f.decode(Double.self, forKey: .y),
                           width: try f.decode(Double.self, forKey: .width), height: try f.decode(Double.self, forKey: .height))
        guard frame.width > 0, frame.height > 0, frame.width <= 4, frame.height <= 4, abs(frame.minX) <= 4, abs(frame.minY) <= 4 else {
            throw FileError("The frame for \(bundleID) should be fractions of the display from 0 to 1, not points.")
        }
        self.init(id: try c.decodeIfPresent(Int.self, forKey: .id) ?? 0, bundleID: bundleID,
                  appName: try c.decodeIfPresent(String.self, forKey: .appName) ?? bundleID,
                  title: try c.decodeIfPresent(String.self, forKey: .title) ?? "", frame: frame)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(bundleID, forKey: .bundleID)
        try c.encode(appName, forKey: .appName)
        try c.encode(title, forKey: .title)
        var f = c.nestedContainer(keyedBy: FrameKeys.self, forKey: .frame)
        // Five places is finer than a point on any display.
        func short(_ v: CGFloat) -> Double { (Double(v) * 100_000).rounded() / 100_000 }
        try f.encode(short(frame.minX), forKey: .x)
        try f.encode(short(frame.minY), forKey: .y)
        try f.encode(short(frame.width), forKey: .width)
        try f.encode(short(frame.height), forKey: .height)
    }
}

extension SavedDisplay: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case displayID, windows, tree }

    public init(from decoder: Decoder) throws {
        try decoder.allowOnly(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var windows = try c.decode([SavedWindow].self, forKey: .windows)
        // Windows written without an id get the next free one.
        var next = (windows.map(\.id).max() ?? 0) + 1
        for i in windows.indices where windows[i].id == 0 { windows[i].id = next; next += 1 }
        let ids = windows.map(\.id)
        if let twice = ids.repeated { throw FileError("Two windows share the id \(twice). Each needs its own.") }

        let tree = try c.decodeIfPresent(Node<Int>.self, forKey: .tree)
        if let twice = tree?.ids.repeated { throw FileError("Window \(twice) is in the tree twice.") }
        if let stray = tree?.ids.first(where: { !ids.contains($0) }) {
            throw FileError("The tree uses window \(stray), which isn't in \"windows\".")
        }
        self.init(displayID: try c.decodeIfPresent(String.self, forKey: .displayID) ?? "", windows: windows, tree: tree)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(displayID, forKey: .displayID)
        try c.encode(tree, forKey: .tree)
        try c.encode(windows, forKey: .windows)
    }
}

extension Array where Element: Hashable {
    var repeated: Element? {
        var seen: Set<Element> = []
        return first { !seen.insert($0).inserted }
    }
}

// MARK: Files

/// workspaces.json
public func decodeWorkspaces(_ data: Data) throws -> [Workspace] {
    let list = try JSONDecoder().decode([Workspace].self, from: data)
    if list.contains(where: { $0.name.trimmingCharacters(in: .whitespaces).isEmpty }) { throw FileError("Every workspace needs a name.") }
    if let twice = list.map({ $0.name.lowercased() }).repeated { throw FileError("Two workspaces are called \"\(twice)\". Names must be different.") }
    return list
}

/// layout.json: the windows on screen now.
public struct CurrentLayout: Codable, Equatable {
    /// The window Focus is on, if any.
    public var focus: Int?
    public var displays: [SavedDisplay]

    public init(focus: Int?, displays: [SavedDisplay]) { self.focus = focus; self.displays = displays }

    enum CodingKeys: String, CodingKey, CaseIterable { case focus, displays }

    public init(from decoder: Decoder) throws {
        try decoder.allowOnly(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        focus = try c.decodeIfPresent(Int.self, forKey: .focus)
        displays = try c.decode([SavedDisplay].self, forKey: .displays)
        if let twice = displays.flatMap({ $0.windows.map(\.id) }).repeated { throw FileError("Window \(twice) is listed twice.") }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(focus, forKey: .focus) // null when off, so it is easy to find
        try c.encode(displays, forKey: .displays)
    }

    /// What an edit asks for, compared with what Retile last wrote.
    public struct Edit: Equatable {
        public var focus: Int??
        /// Display → new tree.
        public var trees: [String: Node<Int>] = [:]
        /// Window → where it should go.
        public var moves: [Int: Move] = [:]
        public struct Move: Equatable { public var displayID: String; public var frame: CGRect }
        public var isEmpty: Bool { focus == nil && trees.isEmpty && moves.isEmpty }
    }

    public func edit(from old: CurrentLayout) throws -> Edit {
        var edit = Edit()
        let before = Dictionary(uniqueKeysWithValues: old.displays.flatMap { d in d.windows.map { ($0.id, (d.displayID, $0.frame)) } })
        for display in displays {
            guard let was = old.displays.first(where: { $0.displayID == display.displayID }) else {
                throw FileError("There is no display \"\(display.displayID)\". Use one of the displayIDs already in the file.")
            }
            for window in display.windows {
                guard let (place, frame) = before[window.id] else {
                    throw FileError("Window \(window.id) isn't on screen. This file only arranges open windows; use workspaces.json to open others.")
                }
                if place != display.displayID || frame != window.frame { edit.moves[window.id] = .init(displayID: display.displayID, frame: window.frame) }
            }
            if let tree = display.tree, tree != was.tree { edit.trees[display.displayID] = tree }
        }
        if focus != old.focus {
            if let focus, before[focus] == nil { throw FileError("Focus is set to window \(focus), which isn't on screen.") }
            edit.focus = .some(focus)
        }
        return edit
    }
}

// MARK: Writing

/// JSON with short values kept on one line, so trees and frames read at a glance.
public func readableJSON<T: Encodable>(_ value: T) throws -> Data {
    let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
    return Data((layOut(object, indent: "") + "\n").utf8)
}

private let keyOrder = Shortcuts.CodingKeys.allCases.map(\.rawValue).filter { $0 != "focus" } + Placement.allCases.map(\.rawValue) + ["name", "focus", "displayID", "id", "bundleID", "appName", "title", "x", "y", "width", "height", "frame", "tree", "windows", "displays"]

private func layOut(_ value: Any, indent: String) -> String {
    let deeper = indent + "  "
    switch value {
    case let array as [Any]:
        let items = array.map { layOut($0, indent: deeper) }
        return wrap("[", items, "]", indent, spaced: false)
    case let object as [String: Any]:
        let keys = object.keys.sorted { (keyOrder.firstIndex(of: $0) ?? -1, $0) < (keyOrder.firstIndex(of: $1) ?? -1, $1) }
        return wrap("{", keys.map { "\(quote($0)): \(layOut(object[$0]!, indent: deeper))" }, "}", indent, spaced: true)
    case let string as String: return quote(string)
    case let number as NSNumber:
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
        return number.stringValue
    default: return "null"
    }
}

private func wrap(_ open: String, _ items: [String], _ close: String, _ indent: String, spaced: Bool) -> String {
    let pad = spaced && !items.isEmpty ? " " : "", line = open + pad + items.joined(separator: ", ") + pad + close
    if line.count <= 90 && !line.contains("\n") { return line }
    return open + "\n" + items.map { indent + "  " + $0 }.joined(separator: ",\n") + "\n" + indent + close
}

private func quote(_ string: String) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    return String(decoding: (try? encoder.encode(string)) ?? Data("\"\"".utf8), as: UTF8.self)
}
