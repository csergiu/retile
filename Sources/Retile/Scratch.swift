import AppKit
import TileCore

/// An overlay for apps you only dip into, such as music or mail. It comes up over your windows on whichever Space
/// you're on, and goes away again. In between its apps stay hidden, and they never take part in tiling or workspaces.
final class Scratch {
    var config = Config() { didSet { changeApps(from: oldValue.scratchApps) } }
    private(set) var isOpen = false
    /// Its windows, in the order the apps are listed, which decides who gets the largest tile.
    private(set) var windows: [Window] = []
    var onChange: () -> Void = {}

    private let place: ([CGWindowID: CGRect], [Window], Display) -> Void
    private lazy var backdrop = Backdrop(color: .black, opacity: 0.62, spaces: .canJoinAllSpaces) { [weak self] in self?.close() }
    private var displayID = ""
    /// What you were using, to go back to.
    private var previous: (app: NSRunningApplication, window: AXUIElement?)?
    /// The app you used last on the scratch screen, which gets the keyboard next time.
    private var lastUsed: String?
    private var hasFocus = false
    private var openedAt = Date.distantPast
    /// Apps that have shown a window, or been asked again for one. Closing it yourself doesn't bring it back.
    private var askedAgain: Set<String> = []
    /// Apps opened for this visit that have yet to show a window.
    private var starting: Set<String> = []
    /// Changes each time it opens or closes, so what was waiting for the last one stops.
    private var turn = 0

    init(place: @escaping ([CGWindowID: CGRect], [Window], Display) -> Void) {
        self.place = place
        // Switching to anything else, with ⌘Tab or a link that opens your browser, puts the scratch screen away.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, self.isOpen, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  WindowSystem.manages(app), !self.contains(app), NSWorkspace.shared.frontmostApplication == app else { return }
            self.close(refocus: false)
        }
    }

    func open(on display: Display) {
        displayID = display.id
        let front = NSWorkspace.shared.frontmostApplication
        previous = front.flatMap { contains($0) ? nil : ($0, WindowSystem.focusedWindow()) }
        isOpen = true
        windows = []; askedAgain = []; starting = []; hasFocus = false
        turn += 1
        openedAt = Date()
        backdrop.showInFront(duration: 0.16)
        for id in config.scratchApps {
            guard let app = running(id) else { starting.insert(id); WindowSystem.open(id); continue }
            Spaces.showEverywhere(app.processIdentifier)
            let all: [AXUIElement] = AXUIElement.app(app.processIdentifier).value(kAXWindowsAttribute) ?? []
            if !all.isEmpty, all.allSatisfy({ $0.value(kAXMinimizedAttribute) == true }) {
                WindowSystem.setHidden(false, app.processIdentifier) // a hidden app's windows stay in the Dock
                all.forEach { $0.set(kAXMinimizedAttribute, kCFBooleanFalse) }
            }
        }
        update() // while they are still hidden, so they turn up in place
        for app in config.scratchApps.compactMap(running) where app.isHidden { WindowSystem.setHidden(false, app.processIdentifier) }
        onChange()
        follow(turn)
    }

    func close(refocus: Bool = true) {
        guard isOpen else { return }
        isOpen = false
        turn += 1
        if let front = NSWorkspace.shared.frontmostApplication, contains(front) { lastUsed = front.bundleIdentifier }
        // Before its apps go, or macOS picks what comes next.
        if refocus, let previous, !previous.app.isTerminated {
            if let window = previous.window {
                window.set(kAXMainAttribute, kCFBooleanTrue)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
            previous.app.activate()
        }
        config.scratchApps.compactMap(running).forEach { WindowSystem.setHidden(true, $0.processIdentifier) }
        backdrop.hide(duration: 0.16)
        previous = nil
        windows = []
        onChange()
        hideLatecomers(turn)
    }

    /// Puts the scratch screen's windows in tiles, whether or not that happens by itself.
    func tile() {
        let displays = Display.all()
        guard !windows.isEmpty, let display = displays.first(where: { $0.id == displayID }) ?? displays.first else { return }
        let area = config.scratchArea(windows: windows.count, in: display.usable)
        let frames = Layout(sharing: windows.map(\.id), in: area).frames(in: area, gap: config.gap)
        place(frames, windows.filter { $0.element.frame != frames[$0.id] }, display)
    }

    /// Lays out windows that have come or gone.
    func update() {
        guard isOpen else { return }
        let before = windows
        windows = config.scratchApps.compactMap(running).flatMap { app in
            // An app too busy to answer still has the windows it had.
            WindowSystem.windows(of: app)?.sorted { $0.id < $1.id } ?? before.filter { $0.pid == app.processIdentifier }
        }
        askedAgain.formUnion(windows.map(\.bundleID))
        starting.subtract(windows.map(\.bundleID))
        if windows.map(\.id) != before.map(\.id) {
            if windows.isEmpty, starting.isEmpty { return close() } // you closed the last one
            if config.tileScratch { tile() }
            onChange()
        }
        if !windows.isEmpty { lift() }
    }

    func displaysChanged() {
        guard isOpen else { return }
        backdrop.rebuildInFront()
        if config.tileScratch { tile() }
        update()
    }

    // MARK: Windows

    /// Keeps looking for a while, because apps take their time to open windows and don't always say when they have.
    private func follow(_ turn: Int) {
        guard self.turn == turn else { return }
        let waited = Date().timeIntervalSince(openedAt)
        var isWaiting = false
        for id in config.scratchApps {
            guard let app = running(id) else { isWaiting = true; continue }
            guard WindowSystem.standardWindows(of: app)?.isEmpty != false else { continue }
            isWaiting = true
            Spaces.showEverywhere(app.processIdentifier) // one that has only just started
            // Reopening an app without windows makes one. One that is still starting needs longer to make its own.
            let started = app.launchDate ?? .distantPast, patience = started > openedAt ? 5 : 0.8
            if app.isFinishedLaunching, Date().timeIntervalSince(max(started, openedAt)) > patience, askedAgain.insert(id).inserted { WindowSystem.open(id) }
        }
        update()
        guard waited < 1 || isWaiting && waited < 20 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (waited < 1 ? 0.05 : 0.25)) { [weak self] in self?.follow(turn) }
    }

    /// An app that was still starting when you put the scratch screen away would turn up over your windows.
    private func hideLatecomers(_ turn: Int) {
        guard self.turn == turn, !starting.isEmpty, Date().timeIntervalSince(openedAt) < 20 else { return }
        for id in starting {
            guard let app = running(id), let windows = WindowSystem.standardWindows(of: app), !windows.isEmpty else { continue }
            Spaces.showEverywhere(app.processIdentifier)
            app.isHidden ? _ = starting.remove(id) : WindowSystem.setHidden(true, app.processIdentifier)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.hideLatecomers(turn) }
    }

    /// Brings any windows behind the backdrop in front of it. The app you're typing in comes last, so it keeps the keyboard.
    private func lift() {
        let covered = Set(backdrop.covered(in: WindowSystem.windowNumbers())), behind = windows.filter { covered.contains($0.id) }
        guard !behind.isEmpty || !hasFocus else { return }
        let front = hasFocus ? NSWorkspace.shared.frontmostApplication?.bundleIdentifier : nil
        let target = windows.first { $0.bundleID == front } ?? windows.first { $0.bundleID == lastUsed } ?? windows[0]
        hasFocus = true
        var pids: [pid_t] = []
        for window in behind where window.pid != target.pid && !pids.contains(window.pid) { pids.append(window.pid) }
        for pid in pids.reversed() + [target.pid] {
            // Unlike activating them, this is done by the time it returns, so several in a row all count.
            AXUIElement.app(pid).set(kAXFrontmostAttribute, kCFBooleanTrue)
            for window in behind where window.pid == pid { AXUIElementPerformAction(window.element, kAXRaiseAction as CFString) }
        }
    }

    // MARK: Apps

    private func contains(_ app: NSRunningApplication) -> Bool { app.bundleIdentifier.map(config.scratchApps.contains) ?? false }
    private func running(_ id: String) -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first }

    private func changeApps(from old: [String]) {
        WindowSystem.scratchApps = Set(config.scratchApps)
        // An app taken off the list goes back to living on one Space, the one you're on.
        for id in old where !config.scratchApps.contains(id) {
            if let app = running(id), let space = Display.all().first?.space { Spaces.show(app.processIdentifier, on: space) }
        }
        if isOpen, old != config.scratchApps { close() }
    }
}
