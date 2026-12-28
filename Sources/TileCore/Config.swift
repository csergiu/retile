import CoreGraphics
import Foundation

/// config.json. Anything left out keeps its default.
public struct Config: Codable, Equatable {
    /// macOS has the last word on this one, so it is brought up to date when Retile starts.
    public var openAtLogin = false
    /// Points between windows and around the edge.
    public var gap: CGFloat = 8
    /// How retiling arranges windows.
    public var tilingStyle = TilingStyle.split
    /// Darkens every window but the one in use.
    public var dimOtherWindows = false
    /// How dark they get: 0.38 is 38% black.
    public var dimAmount: CGFloat = 0.38
    public enum FocusStyle: String, Codable, CaseIterable { case centered, fullScreen }
    public var focusStyle = FocusStyle.centered
    /// Size of the centered window, as shares of the display inside the gap. Nil is automatic.
    public var focusWidth: CGFloat?
    public var focusHeight: CGFloat?
    /// Bundle IDs of the apps on the scratch screen. The first gets the largest tile.
    public var scratchApps: [String] = []
    public var tileScratch = true
    public var shortcuts = Shortcuts()

    public init() {}

    enum CodingKeys: String, CodingKey, CaseIterable {
        case openAtLogin, gap, tilingStyle, dimOtherWindows, dimAmount, focusStyle, focusWidth, focusHeight, scratchApps, tileScratch, shortcuts
    }

    public init(from decoder: Decoder) throws {
        try decoder.allowOnly(CodingKeys.self, ignoring: ["tileAutomatically"]) // a setting until 27 December 2026
        let c = try decoder.container(keyedBy: CodingKeys.self)
        openAtLogin = try c.decodeIfPresent(Bool.self, forKey: .openAtLogin) ?? openAtLogin
        gap = try c.decodeIfPresent(CGFloat.self, forKey: .gap) ?? gap
        if let style = try c.decodeIfPresent(String.self, forKey: .tilingStyle) {
            guard let known = TilingStyle(rawValue: style) else {
                throw FileError("\"tilingStyle\" should be one of \(TilingStyle.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            tilingStyle = known
        }
        dimOtherWindows = try c.decodeIfPresent(Bool.self, forKey: .dimOtherWindows) ?? dimOtherWindows
        dimAmount = try c.decodeIfPresent(CGFloat.self, forKey: .dimAmount) ?? dimAmount
        guard (0.05...0.95).contains(dimAmount) else { throw FileError("\"dimAmount\" should be from 0.05 to 0.95, where 0.38 is 38% darker.") }
        if let style = try c.decodeIfPresent(String.self, forKey: .focusStyle) {
            guard let known = FocusStyle(rawValue: style) else { throw FileError("\"focusStyle\" should be centered or fullScreen.") }
            focusStyle = known
        }
        focusWidth = try c.decodeIfPresent(CGFloat.self, forKey: .focusWidth)
        focusHeight = try c.decodeIfPresent(CGFloat.self, forKey: .focusHeight)
        scratchApps = try c.decodeIfPresent([String].self, forKey: .scratchApps) ?? scratchApps
        if let twice = scratchApps.repeated { throw FileError("\"\(twice)\" is in \"scratchApps\" twice.") }
        tileScratch = try c.decodeIfPresent(Bool.self, forKey: .tileScratch) ?? tileScratch
        shortcuts = try c.decodeIfPresent(Shortcuts.self, forKey: .shortcuts) ?? shortcuts
        guard (0...100).contains(gap) else { throw FileError("\"gap\" should be from 0 to 100 points.") }
        for (name, share) in [("focusWidth", focusWidth), ("focusHeight", focusHeight)] {
            if let share, !(0.2...1).contains(share) {
                throw FileError("\"\(name)\" should be from 0.2 to 1, where 0.8 is 80% of the display, or null for automatic.")
            }
        }
    }

    /// Written out so that an automatic size shows up in the file, as null.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(openAtLogin, forKey: .openAtLogin)
        try c.encode(gap, forKey: .gap)
        try c.encode(tilingStyle, forKey: .tilingStyle)
        try c.encode(dimOtherWindows, forKey: .dimOtherWindows)
        try c.encode(dimAmount, forKey: .dimAmount)
        try c.encode(focusStyle, forKey: .focusStyle)
        try c.encode(focusWidth, forKey: .focusWidth)
        try c.encode(focusHeight, forKey: .focusHeight)
        try c.encode(scratchApps, forKey: .scratchApps)
        try c.encode(tileScratch, forKey: .tileScratch)
        try c.encode(shortcuts, forKey: .shortcuts)
    }
}

public extension Config {
    /// Where Focus puts a window. Full screen leaves the same gap as a single tile.
    func focusFrame(in usable: CGRect) -> CGRect {
        let area = usable.insetBy(dx: gap, dy: gap)
        guard focusStyle == .centered else { return area }
        let share = focusShares(in: usable)
        return CGRect(x: 0, y: 0, width: (area.width * share.width).rounded(), height: (area.height * share.height).rounded()).centred(in: usable)
    }

    /// The width and height of a centered window, as shares of the display inside the gap.
    ///
    /// The part of the display the scratch screen tiles: a comfortable width for each window, with yours still showing around it.
    func scratchArea(windows: Int, in usable: CGRect) -> CGRect {
        let size = CGSize(width: min(usable.width * 0.92, CGFloat(max(windows, 1)) * 1300), height: usable.height * 0.9)
        return CGRect(x: usable.midX - size.width / 2, y: usable.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// Automatic aims for a comfortable width rather than a fixed share: room for a sidebar and content without turning
    /// your head, which is half of an ultrawide but most of a laptop. The rest stays dark, so it still looks like Focus.
    func focusShares(in usable: CGRect) -> CGSize {
        let comfortable = 1700 / max(usable.width - 2 * gap, 1)
        return CGSize(width: focusWidth ?? min(comfortable, 0.9), height: focusHeight ?? 0.95)
    }

    var hasAutomaticFocusSize: Bool { focusWidth == nil && focusHeight == nil }

    /// Takes a size being dragged, in whole percents from 20 to 100. A side that isn't given stays as it is.
    mutating func resizeFocus(width: CGFloat? = nil, height: CGFloat? = nil) {
        func tidy(_ share: CGFloat) -> CGFloat { (min(max(share, 0.2), 1) * 100).rounded() / 100 }
        if let width { focusWidth = tidy(width) }
        if let height { focusHeight = tidy(height) }
    }
}

public struct Shortcuts: Codable, Equatable {
    public var retile = Shortcut("rightcmd+t")!
    public var focus = Shortcut("rightcmd+f")!
    public var scratch = Shortcut("rightcmd+s")!
    public var saveWorkspace = Shortcut("ctrl+alt+cmd+s")!
    /// The first nine workspaces use this with their own number in place of 1.
    public var reloadWorkspace = Shortcut("ctrl+alt+cmd+1")!
    /// Shortcuts that move the current window. One that is missing here has no shortcut.
    public var placements = Dictionary(uniqueKeysWithValues: Placement.allCases.compactMap { p in p.defaultShortcut.map { (p, Shortcut($0)!) } })

    public init() {}

    enum CodingKeys: String, CodingKey, CaseIterable { case retile, focus, scratch, saveWorkspace, reloadWorkspace }

    public init(from decoder: Decoder) throws {
        try decoder.allowOnly(CodingKeys.self, and: Placement.allCases.map(\.rawValue))
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let moves = try decoder.container(keyedBy: AnyKey.self)
        for placement in Placement.allCases {
            let key = AnyKey(stringValue: placement.rawValue)
            if moves.contains(key) { placements[placement] = try moves.decodeIfPresent(Shortcut.self, forKey: key) } // null turns it off
        }
        retile = try c.decodeIfPresent(Shortcut.self, forKey: .retile) ?? retile
        focus = try c.decodeIfPresent(Shortcut.self, forKey: .focus) ?? focus
        scratch = try c.decodeIfPresent(Shortcut.self, forKey: .scratch) ?? scratch
        saveWorkspace = try c.decodeIfPresent(Shortcut.self, forKey: .saveWorkspace) ?? saveWorkspace
        reloadWorkspace = try c.decodeIfPresent(Shortcut.self, forKey: .reloadWorkspace) ?? reloadWorkspace
        guard reloadWorkspace.key == "1" else {
            throw FileError("\"reloadWorkspace\" should end in 1, like ctrl+alt+cmd+1. Workspaces 2 to 9 follow from it.")
        }
        let all = [retile, focus, scratch, saveWorkspace] + (1...9).map(workspace) + Placement.allCases.compactMap { placements[$0] }
        for (i, shortcut) in all.enumerated() where all[..<i].contains(where: shortcut.overlaps) {
            throw FileError("\(shortcut.text) is used for two shortcuts.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(retile, forKey: .retile)
        try c.encode(focus, forKey: .focus)
        try c.encode(scratch, forKey: .scratch)
        try c.encode(saveWorkspace, forKey: .saveWorkspace)
        try c.encode(reloadWorkspace, forKey: .reloadWorkspace)
        var moves = encoder.container(keyedBy: AnyKey.self)
        for placement in Placement.allCases { try moves.encode(placements[placement], forKey: AnyKey(stringValue: placement.rawValue)) }
    }

    public func workspace(_ number: Int) -> Shortcut { Shortcut(modifiers: reloadWorkspace.modifiers, key: "\(number)") }
}

public struct Shortcut: Codable, Hashable {
    public enum Modifier: String, CaseIterable {
        case ctrl, alt, leftAlt = "leftalt", rightAlt = "rightalt", shift, cmd, leftCmd = "leftcmd", rightCmd = "rightcmd"

        /// The same key without a side.
        public var anySide: Modifier {
            switch self {
            case .leftAlt, .rightAlt: .alt
            case .leftCmd, .rightCmd: .cmd
            default: self
            }
        }
    }

    /// Single keys that can be held with F for Focus.
    public static let powerKeys: [(modifier: Modifier, name: String)] = [
        (.leftAlt, "Left Option"), (.rightAlt, "Right Option"), (.leftCmd, "Left Command"), (.rightCmd, "Right Command"), (.ctrl, "Control"),
    ]

    public let modifiers: Set<Modifier>
    public let key: String

    public init(modifiers: Set<Modifier>, key: String) { self.modifiers = modifiers; self.key = key }

    /// Reads "ctrl+alt+cmd+t". Nil if a part isn't known, or without ctrl, alt or cmd to hold.
    public init?(_ text: String) {
        let names: [String: Modifier] = ["ctrl": .ctrl, "control": .ctrl, "alt": .alt, "option": .alt, "opt": .alt,
                                         "shift": .shift, "cmd": .cmd, "command": .cmd,
                                         "leftalt": .leftAlt, "leftoption": .leftAlt, "rightalt": .rightAlt, "rightoption": .rightAlt,
                                         "leftcmd": .leftCmd, "leftcommand": .leftCmd, "rightcmd": .rightCmd, "rightcommand": .rightCmd]
        var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.popLast(), Self.keys[key] != nil else { return nil }
        let held = parts.compactMap { names[$0] }
        guard held.count == parts.count, held.contains(where: { $0 != .shift }) else { return nil }
        self.init(modifiers: Set(held), key: key)
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let shortcut = Shortcut(text) else {
            throw FileError("\"\(text)\" isn't a shortcut. Join ctrl, alt, shift or cmd to a key with +, like ctrl+alt+cmd+t.")
        }
        self = shortcut
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(text)
    }

    public var text: String { (Modifier.allCases.filter(modifiers.contains).map(\.rawValue) + [key]).joined(separator: "+") }

    /// How macOS draws it: ⌃⌥⌘T.
    public var symbols: [String] {
        let marks: [Modifier: String] = [.ctrl: "⌃", .alt: "⌥", .shift: "⇧", .cmd: "⌘", .leftAlt: "Left ⌥",
                                         .rightAlt: "Right ⌥", .leftCmd: "Left ⌘", .rightCmd: "Right ⌘"]
        let named = ["space": "Space", "return": "↩", "tab": "⇥", "escape": "⎋", "delete": "⌫", "left": "←", "right": "→", "up": "↑", "down": "↓"]
        return Modifier.allCases.filter(modifiers.contains).map { marks[$0]! } + [named[key] ?? key.uppercased()]
    }

    /// True if it matters which of two like keys is held.
    public var hasSide: Bool { modifiers.contains { $0 != $0.anySide } }

    /// True if one key press could mean both.
    func overlaps(_ other: Shortcut) -> Bool {
        guard key == other.key, Set(modifiers.map(\.anySide)) == Set(other.modifiers.map(\.anySide)) else { return false }
        return !modifiers.contains { mine in other.modifiers.contains { $0 != mine && $0.anySide == mine.anySide && $0 != $0.anySide && mine != mine.anySide } }
    }

    /// Compares with a key event's flags, which say which side each key is on.
    public func matches(keyCode: Int, flags: UInt64) -> Bool {
        guard keyCode == self.keyCode else { return false }
        func held(_ mask: UInt64) -> Bool { flags & mask != 0 }
        func fits(_ any: Modifier, _ left: Modifier, _ right: Modifier, _ either: UInt64, _ leftMask: UInt64, _ rightMask: UInt64) -> Bool {
            if modifiers.contains(any) { return held(either) }
            return held(either) == (modifiers.contains(left) || modifiers.contains(right))
                && held(leftMask) == modifiers.contains(left) && held(rightMask) == modifiers.contains(right)
        }
        return held(0x40000) == modifiers.contains(.ctrl) && held(0x20000) == modifiers.contains(.shift)
            && fits(.alt, .leftAlt, .rightAlt, 0x80000, 0x20, 0x40) && fits(.cmd, .leftCmd, .rightCmd, 0x100000, 0x08, 0x10)
    }

    public var keyCode: Int { Self.keys[key]! }

    /// Key positions on a US keyboard, as Carbon numbers them.
    private static let keys: [String: Int] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51, "escape": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]
}
