import AppKit

/// Which macOS Space is showing on each display. There is no public API for this, so it reads state from SkyLight.
/// The one thing it changes is where the scratch screen's apps show up, like Assign To in the Dock's menus.
/// If a symbol ever goes away, everything counts as one Space.
enum Spaces {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func load<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(handle, name).map { unsafeBitCast($0, to: type) }
    }

    private static let connection = load("CGSMainConnectionID", as: (@convention(c) () -> Int32).self)?() ?? 0
    private static let currentSpace = load("CGSManagedDisplayGetCurrentSpace", as: (@convention(c) (Int32, CFString) -> UInt64).self)
    private static let spaceType = load("CGSSpaceGetType", as: (@convention(c) (Int32, UInt64) -> Int32).self)
    private static let spacesForWindows = load("CGSCopySpacesForWindows", as: (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self)

    private static let assignToAll = load("SLSProcessAssignToAllSpaces", as: (@convention(c) (Int32, pid_t) -> Int32).self)
    private static let assignToOne = load("SLSProcessAssignToSpace", as: (@convention(c) (Int32, pid_t, UInt64) -> Int32).self)

    /// Puts an app's windows, and any it opens later, on every Space. Lasts until the app quits.
    static func showEverywhere(_ pid: pid_t) { _ = assignToAll?(connection, pid) }
    static func show(_ pid: pid_t, on space: UInt64) { _ = assignToOne?(connection, pid, space) }

    static func current(onDisplay uuid: String) -> UInt64 {
        // With "Displays have separate Spaces" off, all displays share the one called "Main".
        let id = NSScreen.screensHaveSeparateSpaces ? uuid : "Main"
        return currentSpace?(connection, id as CFString) ?? 0
    }

    static func isFullScreen(_ space: UInt64) -> Bool {
        spaceType.map { $0(connection, space) != 0 } ?? false
    }

    /// Empty when unknown.
    static func containing(_ window: CGWindowID) -> Set<UInt64> {
        let allSpaces: Int32 = 7
        let result = spacesForWindows?(connection, allSpaces, [NSNumber(value: window)] as CFArray)?.takeRetainedValue()
        return Set((result as? [NSNumber] ?? []).map(\.uint64Value))
    }
}

struct Display {
    let id: String
    let space: UInt64
    /// Area free of the menu bar and Dock, in top-left-origin coordinates like the Accessibility API.
    let usable: CGRect
    let full: CGRect

    var key: SpaceKey { SpaceKey(display: id, space: space) }

    static func all() -> [Display] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
            let id = CFUUIDCreateString(nil, uuid) as String
            return Display(id: id, space: Spaces.current(onDisplay: id), usable: flip(screen.visibleFrame), full: flip(screen.frame))
        }
    }
}

struct SpaceKey: Hashable {
    let display: String
    let space: UInt64
}

extension [Display] {
    /// The display holding most of `frame`, or the nearest one.
    func owning(_ frame: CGRect) -> Display? {
        func overlap(_ d: Display) -> CGFloat { let i = d.full.intersection(frame); return i.isNull ? 0 : i.width * i.height }
        func gap(_ d: Display) -> CGFloat { hypot(d.full.midX - frame.midX, d.full.midY - frame.midY) }
        return self.max { (overlap($0), -gap($0)) < (overlap($1), -gap($1)) }
    }
}
