import AppKit
import ApplicationServices

// Links an accessibility element to its window number. Private, but long-stable and used by most window managers.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

struct Window {
    let id: CGWindowID
    let pid: pid_t
    let element: AXUIElement
    let bundleID: String
    let appName: String
    let title: String
    let frame: CGRect
}

extension AXUIElement {
    static func app(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5) // a hung app must not hang us
        return app
    }

    func value<T>(_ attribute: String, as type: T.Type = T.self) -> T? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &raw) == .success else { return nil }
        return raw as? T
    }

    func set(_ attribute: String, _ value: CFTypeRef) {
        AXUIElementSetAttributeValue(self, attribute as CFString, value)
    }

    func canSet(_ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, attribute as CFString, &settable) == .success && settable.boolValue
    }

    var windowID: CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(self, &id) == .success && id != 0 ? id : nil
    }

    var frame: CGRect? {
        guard let p: AXValue = value(kAXPositionAttribute), let s: AXValue = value(kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p, .cgPoint, &origin), AXValueGetValue(s, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func setOrigin(_ origin: CGPoint) {
        var origin = origin
        set(kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
    }

    func setSize(_ size: CGSize) {
        var size = size
        set(kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
    }
}

enum WindowSystem {
    struct Snapshot {
        var windows: [Window] = []
        /// On-screen windows of apps that did not answer. They still exist, so keep their tiles.
        var unanswered: Set<CGWindowID> = []
    }

    #if DEBUG
    /// Limits the app to bundle IDs with this prefix so it can be tried without touching real windows.
    static let only = ProcessInfo.processInfo.environment["RETILE_ONLY"]
    #endif

    /// Bundle IDs of the scratch screen's apps, which are left out of snapshots.
    static var scratchApps: Set<String> = []

    static func manages(_ app: NSRunningApplication) -> Bool {
        #if DEBUG
        if let only, app.bundleIdentifier?.hasPrefix(only) != true { return false }
        #endif
        return app.activationPolicy == .regular && app.processIdentifier != getpid() && !app.isTerminated
    }

    /// Resizable, standard windows visible right now, apart from the scratch screen's.
    static func snapshot() -> Snapshot {
        var onScreen: [pid_t: Set<CGWindowID>] = [:]
        for info in windowList(.optionOnScreenOnly) { onScreen[info.pid, default: []].insert(info.id) }

        var result = Snapshot()
        for (pid, ids) in onScreen {
            guard let app = NSRunningApplication(processIdentifier: pid), manages(app), !scratchApps.contains(app.bundleIdentifier ?? "") else { continue }
            if let windows = windows(of: app, ids) { result.windows += windows } else { result.unanswered.formUnion(ids) }
        }
        // Left to right, then top to bottom, so a first layout follows what is on screen.
        result.windows.sort { ($0.frame.minX, $0.frame.minY, $0.id) < ($1.frame.minX, $1.frame.minY, $1.id) }
        return result
    }

    /// An app's resizable, standard windows on this Space, or just the ones on screen. Nil if it doesn't answer.
    static func windows(of app: NSRunningApplication, _ onScreen: Set<CGWindowID>? = nil) -> [Window]? {
        let pid = app.processIdentifier
        guard let elements: [AXUIElement] = AXUIElement.app(pid).value(kAXWindowsAttribute) else { return nil }
        return elements.compactMap { element in
            guard let id = element.windowID, onScreen?.contains(id) != false,
                  element.value(kAXSubroleAttribute) == kAXStandardWindowSubrole,
                  element.value(kAXMinimizedAttribute) != true,
                  element.value("AXFullScreen") != true,
                  element.canSet(kAXSizeAttribute), element.canSet(kAXPositionAttribute),
                  let frame = element.frame else { return nil }
            return Window(id: id, pid: pid, element: element, bundleID: app.bundleIdentifier ?? "",
                          appName: app.localizedName ?? "", title: element.value(kAXTitleAttribute) ?? "", frame: frame)
        }
    }

    /// Everything on screen from front to back, whatever its level.
    static func windowNumbers() -> [CGWindowID] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { $0[kCGWindowNumber] as? CGWindowID }
    }

    /// Starts an app, or asks one without windows to make one, without bringing it to the front.
    static func open(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    /// Normal-level windows. Pass `.optionAll` to include other Spaces.
    static func windowList(_ option: CGWindowListOption) -> [(id: CGWindowID, pid: pid_t)] {
        let list = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { info in
            guard info[kCGWindowLayer] as? Int == 0, (info[kCGWindowAlpha] as? Double ?? 1) > 0,
                  let id = info[kCGWindowNumber] as? CGWindowID, let pid = info[kCGWindowOwnerPID] as? pid_t else { return nil }
            return (id, pid)
        }
    }

    /// The window in use, resizable or not, unless it is full screen.
    static func currentWindow() -> Window? {
        guard let app = NSWorkspace.shared.frontmostApplication, let element = focusedWindow(), let id = element.windowID,
              element.value("AXFullScreen") != true, element.canSet(kAXPositionAttribute), let frame = element.frame else { return nil }
        return Window(id: id, pid: app.processIdentifier, element: element, bundleID: app.bundleIdentifier ?? "",
                      appName: app.localizedName ?? "", title: "", frame: frame)
    }

    /// An app's ordinary windows on this Space, minimized ones too. Nil if it doesn't answer.
    static func standardWindows(of app: NSRunningApplication) -> [AXUIElement]? {
        let windows: [AXUIElement]? = AXUIElement.app(app.processIdentifier).value(kAXWindowsAttribute)
        return windows?.filter { $0.value(kAXSubroleAttribute) == kAXStandardWindowSubrole }
    }

    /// "New Window" in an app's menus, or "New Finder Window". Only by name: ⌘N is often a new note, email or chat.
    static func newWindowCommand(of app: NSRunningApplication) -> AXUIElement? {
        func children(_ element: AXUIElement) -> [AXUIElement] { element.value(kAXChildrenAttribute) ?? [] }
        guard let bar: AXUIElement = AXUIElement.app(app.processIdentifier).value(kAXMenuBarAttribute) else { return nil }
        let names = ["New Window", "New \(app.localizedName ?? "") Window"]
        for menu in children(bar).dropFirst().flatMap(children) { // after the Apple menu
            if let item = children(menu).first(where: { names.contains($0.value(kAXTitleAttribute) ?? "") && children($0).isEmpty }) { return item }
        }
        return nil
    }

    static func setHidden(_ hidden: Bool, _ pid: pid_t) {
        AXUIElement.app(pid).set(kAXHiddenAttribute, hidden ? kCFBooleanTrue : kCFBooleanFalse)
    }

    static func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication, manages(app) else { return nil }
        return AXUIElement.app(app.processIdentifier).value(kAXFocusedWindowAttribute)
    }

    static func setFrame(_ frame: CGRect, of window: Window, within bounds: CGRect) {
        // Some apps animate or ignore resizes while this is on.
        let app = AXUIElement.app(window.pid), enhanced = "AXEnhancedUserInterface"
        let wasEnhanced = app.value(enhanced) == true
        if wasEnhanced { app.set(enhanced, kCFBooleanFalse) }
        defer { if wasEnhanced { app.set(enhanced, kCFBooleanTrue) } }

        // Size, move, size: macOS clips a resize to the display the window is on.
        window.element.setSize(frame.size)
        window.element.setOrigin(frame.origin)
        window.element.setSize(frame.size)

        // A window with a minimum size can come out larger than its tile. Keep it on screen.
        if let actual = window.element.frame, actual.maxX > bounds.maxX + 1 || actual.maxY > bounds.maxY + 1 {
            window.element.setOrigin(CGPoint(x: max(bounds.minX, min(actual.minX, bounds.maxX - actual.width)),
                                             y: max(bounds.minY, min(actual.minY, bounds.maxY - actual.height))))
        }
    }
}
