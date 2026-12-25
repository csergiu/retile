import AppKit
import TileCore

/// Keeps one layout per Space and moves windows only when that layout changes.
/// Windows are never held in place: once resized, they are free until their own tile changes or you retile.
final class Tiler {
    private struct SpaceState {
        var layout = Layout<CGWindowID>()
        /// False until the whole Space has been laid out once, and after changes that were not applied.
        var tiled = false
    }

    /// A workspace being reloaded. Apps may still be opening their windows.
    private struct Reload {
        let workspace: Workspace
        /// Saved display index → the Space it is being placed on.
        let targets: [Int: SpaceKey]
        var placed: [Int: [Int: CGWindowID]] = [:]
        let deadline = Date().addingTimeInterval(20)
    }

    var config = Config() {
        didSet {
            // Only tile now if you asked for tiling: with it off, windows stay put until you retile.
            guard observer != nil, config.tileAutomatically, !isFocusing else { return }
            if !oldValue.tileAutomatically || config.gap != oldValue.gap { retile() }
        }
    }

    /// One window centred on its own, and what it takes to put everything back.
    private struct Focus {
        let window: Window
        /// Where the window was before.
        let frame: CGRect
        let hiddenApps: [pid_t]
        let minimized: [Window]
    }

    /// Focus ended, but hidden windows take a moment to come back.
    private struct Returning {
        let window: Window
        let windows: Set<CGWindowID>
        let deadline = Date().addingTimeInterval(1.5)
        /// Until then its position is somewhere on the way.
        var arrived: Bool
        var then: () -> Void = {}
    }

    var isFocusing: Bool { focusing != nil }
    var onFocusChange: () -> Void = {}

    /// Called often, whenever windows open, close, move or change tiles.
    var onLayoutChange: () -> Void = {}

    /// Told which apps could not be placed when a reload finishes incomplete.
    var onIncompleteReload: (_ workspace: String, _ apps: [String]) -> Void = { _, _ in }

    private var spaces: [SpaceKey: SpaceState] = [:]
    private var owners: [CGWindowID: pid_t] = [:]
    private var focus: [CGWindowID] = []
    private var focusing: Focus?
    private var returning: Returning?
    private var reload: Reload?
    /// How many times each window has been placed, so a late correction never undoes a newer move.
    private var placements: [CGWindowID: Int] = [:]
    /// Where windows were before they were sent somewhere, and where they were sent.
    private var beforeMove: [CGWindowID: CGRect] = [:]
    private var afterMove: [CGWindowID: CGRect] = [:]
    private let backdrop = Backdrop()
    private var observer: WindowObserver?
    private var pendingSync: DispatchWorkItem?

    func start() {
        observer = WindowObserver(onChange: { [weak self] in self?.scheduleSync() }, onMove: { [weak self] in self?.onLayoutChange() })
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            for key in self.spaces.keys { self.spaces[key]!.tiled = false }
            self.scheduleSync()
        }
        sync()
    }

    // MARK: Commands

    /// Puts every window on the active Space back in a tile. A window dragged onto another tile takes it.
    @discardableResult
    func retile() -> Bool {
        if leavingFocus(then: { [weak self] in self?.retile() }) { return true }
        reload = nil
        let (snapshot, displays) = sync(moving: false)
        guard let display = activeDisplay(displays), !Spaces.isFullScreen(display.space), var state = spaces[display.key] else { return false }
        let windows = snapshot.windows.filter { state.layout.ids.contains($0.id) }
        state.layout.adopt(centres: Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0.frame.centre) }), in: display.usable)
        state.tiled = true
        spaces[display.key] = state
        place(state.layout.frames(in: display.usable, gap: config.gap), windows, on: display)
        return true
    }

    func capture(name: String) -> Workspace {
        let (snapshot, displays) = sync(moving: false)
        return Workspace(name: name, displays: describe(snapshot, displays))
    }

    /// What is on screen, without touching any layout.
    func currentLayout() -> CurrentLayout {
        CurrentLayout(focus: focusing.map { Int($0.window.id) }, displays: describe(WindowSystem.snapshot(), Display.all()))
    }

    /// The window that commands apply to: the focused one, the last one that was, or the one in front.
    var currentWindow: CGWindowID? {
        if let id = WindowSystem.focusedWindow()?.windowID { return id }
        let frontToBack = WindowSystem.windowList(.optionOnScreenOnly).map(\.id)
        return focus.first(where: frontToBack.contains) ?? frontToBack.first { owners[$0] != nil }
    }

    /// Where windows would go on retiling now, as fractions of their display.
    func retilePreview() -> [Int: CGRect] {
        let windows = WindowSystem.snapshot().windows
        return Display.all().reduce(into: [:]) { result, display in
            guard var layout = spaces[display.key]?.layout else { return }
            let mine = windows.filter { layout.ids.contains($0.id) }
            layout.adopt(centres: Dictionary(uniqueKeysWithValues: mine.map { ($0.id, $0.frame.centre) }), in: display.usable)
            for (id, frame) in layout.frames(in: display.usable, gap: config.gap) { result[Int(id)] = frame.relative(to: display.usable) }
        }
    }

    /// Where Restore would put a window.
    func restorePreview(_ id: CGWindowID) -> CGRect? {
        beforeMove[id].flatMap { frame in Display.all().owning(frame).map { frame.relative(to: $0.usable) } }
    }

    private func describe(_ snapshot: WindowSystem.Snapshot, _ displays: [Display]) -> [SavedDisplay] {
        displays.compactMap { display -> SavedDisplay? in
            guard let layout = spaces[display.key]?.layout else { return nil }
            let windows = snapshot.windows.filter { layout.ids.contains($0.id) }
            guard !windows.isEmpty else { return nil }
            let visible = Set(windows.map(\.id))
            return SavedDisplay(
                displayID: display.id,
                windows: windows.map {
                    SavedWindow(id: Int($0.id), bundleID: $0.bundleID, appName: $0.appName, title: $0.title, frame: $0.frame.relative(to: display.usable))
                },
                tree: layout.root?.compactMap { visible.contains($0) ? Int($0) : nil })
        }
    }

    /// Carries out changes made in layout.json.
    func apply(_ edit: CurrentLayout.Edit) {
        if leavingFocus(then: { [weak self] in self?.apply(edit) }) { return }
        reload = nil
        let (snapshot, displays) = sync(moving: false)

        for display in displays {
            guard let tree = edit.trees[display.id], var state = spaces[display.key] else { continue }
            let open = Set(snapshot.windows.map(\.id)), old = state.layout.ids
            state.layout = Layout(root: tree.compactMap { CGWindowID(exactly: $0).flatMap { open.contains($0) ? $0 : nil } })
            // A window can only be in one tree, and one left out keeps a place at the end.
            for other in displays where other.key != display.key { state.layout.ids.forEach { spaces[other.key]?.layout.remove($0) } }
            for id in old where edit.moves[Int(id)].map({ $0.displayID == display.id }) ?? true { state.layout.insert(id, in: display.usable) }
            state.tiled = true
            spaces[display.key] = state
            place(state.layout.frames(in: display.usable, gap: config.gap), snapshot.windows, on: display)
        }
        for display in displays {
            let moves = edit.moves.filter { $0.value.displayID == display.id }
            let frames = moves.map { (CGWindowID($0.key), $0.value.frame.absolute(in: display.usable)) }
            place(Dictionary(uniqueKeysWithValues: frames), snapshot.windows, on: display)
        }
        if let focus = edit.focus ?? nil { toggleFocus(on: CGWindowID(focus)) }
        onLayoutChange()
    }

    func reload(_ workspace: Workspace) {
        if leavingFocus(then: { [weak self] in self?.reload(workspace) }) { return }
        let displays = Display.all()
        guard let main = displays.first else { return }
        let targets = workspace.displays.enumerated().map { i, saved in
            (i, (displays.first { $0.id == saved.displayID } ?? main).key)
        }
        reload = Reload(workspace: workspace, targets: Dictionary(uniqueKeysWithValues: targets))
        bringBack(workspace)
        sync()
    }

    /// Opens, unhides or unminimizes what a workspace needs.
    private func bringBack(_ workspace: Workspace) {
        let needed = Dictionary(grouping: workspace.displays.flatMap(\.windows), by: \.bundleID)
        let visible = Dictionary(grouping: WindowSystem.snapshot().windows, by: \.bundleID)
        for (bundleID, saved) in needed {
            let missing = saved.count - (visible[bundleID]?.count ?? 0)
            guard missing > 0 else { continue }
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
                open(bundleID); continue
            }
            app.unhide()
            let windows: [AXUIElement] = AXUIElement.app(app.processIdentifier).value(kAXWindowsAttribute) ?? []
            let minimized = windows.filter { $0.value(kAXMinimizedAttribute) == true }
            let byTitle = minimized.sorted { a, b in
                func isSaved(_ w: AXUIElement) -> Bool { saved.contains { $0.title == w.value(kAXTitleAttribute) } }
                return isSaved(a) && !isSaved(b)
            }
            byTitle.prefix(missing).forEach { $0.set(kAXMinimizedAttribute, kCFBooleanFalse) }

            // Reopening an app with no windows makes one. If its windows are on another Space,
            // reopening would switch you there, so leave it alone.
            let elsewhere = WindowSystem.windowList(.optionAll).contains {
                $0.pid == app.processIdentifier && !Spaces.containing($0.id).isEmpty
            }
            if windows.isEmpty && !elsewhere { open(bundleID) }
        }
    }

    private func open(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    // MARK: Moving the current window

    /// Sends the current window somewhere. Its tile stays its own, so retiling brings it back.
    /// Returns false when there is nothing to move, or nothing to restore.
    func move(to placement: Placement) -> Bool {
        // From the panel, Retile itself may still be in front, so use the last window that had focus.
        let current = currentWindow
        guard let window = WindowSystem.currentWindow() ?? WindowSystem.snapshot().windows.first(where: { $0.id == current }),
              let display = Display.all().owning(window.frame) else { return false }

        if placement == .restore {
            guard let frame = beforeMove.removeValue(forKey: window.id) else { return false }
            afterMove[window.id] = nil
            place([window.id: frame], [window], on: display)
            return true
        }
        guard var frame = placement.frame(for: window.frame, in: display.usable, gap: config.gap) else { return false }
        if !window.element.canSet(kAXSizeAttribute) {
            guard ![.smaller, .larger].contains(placement) else { return false }
            frame = window.frame.centred(in: frame) // can't fill it, so sit in the middle of it
        }
        // Several moves in a row restore to where the window was before the first.
        if afterMove[window.id] != window.frame { beforeMove[window.id] = window.frame }
        place([window.id: frame], [window], on: display)
        afterMove[window.id] = window.element.frame
        return true
    }

    // MARK: Focus

    /// Centres the current window in a square and hides the rest, or puts everything back.
    /// Returns false when there is no window to focus on.
    @discardableResult
    func toggleFocus(on id: CGWindowID? = nil) -> Bool {
        if focusing != nil { endFocus(); return true }
        if returning != nil { returning!.then = { [weak self] in self?.toggleFocus(on: id) }; return true }

        let (snapshot, displays) = sync(moving: false)
        // From the panel, Retile itself is in front, so use the last window that had focus.
        let current = id ?? currentWindow
        guard let window = snapshot.windows.first(where: { $0.id == current }),
              let display = displays.owning(window.frame) else { return false }
        reload = nil

        let apps = Set(WindowSystem.windowList(.optionOnScreenOnly).map(\.pid)).filter { pid in
            pid != window.pid && NSRunningApplication(processIdentifier: pid).map(WindowSystem.manages) == true
        }
        // Hiding works on whole apps, so the app's own other windows are minimized instead.
        let siblings = snapshot.windows.filter { $0.pid == window.pid && $0.id != window.id }
        focusing = Focus(window: window, frame: window.frame, hiddenApps: Array(apps), minimized: siblings)

        if id != nil { NSRunningApplication(processIdentifier: window.pid)?.activate() }
        let square = display.usable.centredSquare(share: config.focusHeight, gap: config.gap)
        if animates { backdrop.show(behind: window.id, duration: 0.2) }
        glide(window, to: square, on: display) { [weak self] arrived in
            guard let self, self.focusing?.window.id == window.id else { return }
            // A window that can't be that size still belongs in the middle.
            if arrived, let actual = window.element.frame { window.element.setOrigin(actual.centred(in: display.usable).origin) }
            siblings.forEach { $0.element.set(kAXMinimizedAttribute, kCFBooleanTrue) }
            apps.forEach { WindowSystem.setHidden(true, $0) }
            // Give them a moment to go before the blur lifts.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                if self?.focusing?.window.id == window.id { self?.backdrop.hide(duration: 0.25) }
            }
        }
        onFocusChange()
        onLayoutChange()
        return true
    }

    func endFocus(animated: Bool = true, then: @escaping () -> Void = {}) {
        guard let focus = focusing else { return }
        focusing = nil
        backdrop.hide(duration: 0.15)
        // Coming out of the Dock keeps an app too busy to glide, so its other windows wait until this one has arrived.
        let bringBack = { focus.minimized.forEach { $0.element.set(kAXMinimizedAttribute, kCFBooleanFalse) } }
        focus.hiddenApps.forEach { WindowSystem.setHidden(false, $0) }
        var arrived = false
        if let display = Display.all().owning(focus.frame) {
            let isMinimized = focus.window.element.value(kAXMinimizedAttribute) == true
            glide(focus.window, to: focus.frame, on: display, animated: animated && !isMinimized) { [weak self] _ in
                bringBack()
                arrived = true
                self?.returning?.arrived = true
            }
        } else {
            bringBack()
            arrived = true
        }

        let expected = Set(spaces.values.flatMap(\.layout.ids)).filter { id in
            owners[id].map { focus.hiddenApps.contains($0) } == true || focus.minimized.contains { $0.id == id }
        }
        returning = Returning(window: focus.window, windows: expected, arrived: arrived, then: then)
        onFocusChange()
        waitForReturn()
    }

    /// Leaves tiling paused until the windows are back, so their tiles are still theirs.
    private func waitForReturn() {
        guard let current = returning else { return }
        let onScreen = Set(WindowSystem.windowList(.optionOnScreenOnly).map(\.id))
        guard current.arrived && current.windows.isSubset(of: onScreen) || Date() > current.deadline else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.waitForReturn() }
            return
        }
        returning = nil
        // Windows coming out of the Dock take over their app, so make the one you were using current again.
        // Skip it if you minimized it or moved on: raising would bring it back.
        let window = current.window
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid,
           window.element.value(kAXMinimizedAttribute) == false {
            window.element.set(kAXMainAttribute, kCFBooleanTrue)
            AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        }
        sync()
        current.then()
    }

    /// Runs `action` once Focus is over and the windows are back. Returns false if there is nothing to wait for.
    private func leavingFocus(then action: @escaping () -> Void) -> Bool {
        if focusing != nil { endFocus(then: action); return true }
        if returning != nil { returning!.then = action; return true }
        return false
    }

    /// Closing, minimizing or hiding the focused window ends Focus, so you are never left with an empty screen.
    private func checkFocus() {
        guard let window = focusing?.window else { return }
        let exists = WindowSystem.windowList(.optionAll).contains { $0.id == window.id }
        let hidden = NSRunningApplication(processIdentifier: window.pid)?.isHidden ?? true
        if !exists || hidden || window.element.windowID == nil || window.element.value(kAXMinimizedAttribute) == true { endFocus() }
    }

    // MARK: Following window changes

    private func scheduleSync(after delay: TimeInterval = 0.12, settle: Bool = true) {
        pendingSync?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Mid-drag (such as pulling a tab out of a browser): wait for the mouse to come up.
            if NSEvent.pressedMouseButtons & 1 != 0 { return self.scheduleSync(after: 0.2) }
            self.sync()
            // Windows can appear on screen, or leave it, shortly after the event that announced them.
            if settle { self.scheduleSync(after: 0.5, settle: false) }
        }
        pendingSync = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    @discardableResult
    private func sync(moving: Bool = true) -> (WindowSystem.Snapshot, [Display]) {
        let snapshot = WindowSystem.snapshot(), displays = Display.all()
        observer?.watchForClose(snapshot.windows)
        defer { noteFocus(); onLayoutChange() }
        // Hidden windows are not closed ones: leave every layout alone until they are back.
        if focusing != nil { checkFocus(); return (snapshot, displays) }
        if returning != nil { return (snapshot, displays) }

        var members: [SpaceKey: [Window]] = [:]
        let showing = Set(displays.map(\.space))
        for window in snapshot.windows {
            let on = Spaces.containing(window.id)
            guard on.isEmpty || !on.isDisjoint(with: showing), let display = displays.owning(window.frame) else { continue }
            members[display.key, default: []].append(window)
        }

        if moving, reload != nil, continueReload(members, displays) { return (snapshot, displays) }

        let before = Set(displays.flatMap { spaces[$0.key]?.layout.ids ?? [] })
        let now = Set(snapshot.windows.map(\.id))
        for display in displays where !Spaces.isFullScreen(display.space) {
            let windows = members[display.key] ?? []
            let isNew = spaces[display.key] == nil
            var state = spaces[display.key] ?? SpaceState()
            let old = state.layout.tiles(in: display.usable)

            let kept = state.layout.ids.filter(snapshot.unanswered.contains).map { Layout.Member(id: $0, pid: owners[$0] ?? 0) }
            let change = state.layout.reconcile(with: windows.map { .init(id: $0.id, pid: $0.pid) } + kept,
                                                owners: owners, focus: focus, in: display.usable)
            if isNew {
                state.layout.adopt(centres: Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0.frame.centre) }), in: display.usable)
            }
            defer { spaces[display.key] = state }

            // A window dragged to another display changes both layouts, but should stay where it was dropped.
            let opened = change.added.filter { !before.contains($0) }
            let closed = change.removed.filter { !now.contains($0) }
            guard !isNew, !change.isEmpty else { continue }
            guard moving, config.tileAutomatically else { state.tiled = false; continue }
            guard !opened.isEmpty || !closed.isEmpty else { continue }

            let frames = state.layout.frames(in: display.usable, gap: config.gap)
            if state.tiled {
                let new = state.layout.tiles(in: display.usable)
                place(frames.filter { old[$0.key] != new[$0.key] }, windows, on: display)
            } else if !opened.isEmpty {
                state.tiled = true
                place(frames, windows, on: display)
            }
        }
        snapshot.windows.forEach { owners[$0.id] = $0.pid }
        return (snapshot, displays)
    }

    private func noteFocus() {
        guard let id = WindowSystem.focusedWindow()?.windowID else { return }
        focus = [id] + focus.filter { $0 != id }.prefix(50)
    }

    // MARK: Reloading

    /// Places any saved windows that have turned up. Returns false once there is nothing left to do.
    private func continueReload(_ members: [SpaceKey: [Window]], _ displays: [Display]) -> Bool {
        guard var current = reload else { return false }
        let open = members.values.flatMap { $0 }

        var taken = Set(current.placed.values.flatMap(\.values))
        for exactPass in [true, false] {
            for (d, saved) in current.workspace.displays.enumerated() {
                guard let display = displays.first(where: { $0.key == current.targets[d] }) else { continue }
                let waiting = saved.windows.enumerated().filter { current.placed[d]?[$0.offset] == nil }
                let free = open.filter { window in
                    !taken.contains(window.id) &&
                        (!exactPass || waiting.contains { $0.element.bundleID == window.bundleID && $0.element.title == window.title })
                }
                let matches = matchWindows(Dictionary(uniqueKeysWithValues: waiting.map { ($0.offset, $0.element) }),
                                           to: free.map { Candidate(id: $0.id, bundleID: $0.bundleID, title: $0.title) })
                var frames: [CGWindowID: CGRect] = [:]
                for (index, id) in matches {
                    if exactPass, open.first(where: { $0.id == id })?.title != saved.windows[index].title { continue }
                    current.placed[d, default: [:]][index] = id
                    taken.insert(id)
                    frames[id] = saved.windows[index].frame.absolute(in: display.usable)
                }
                place(frames, open, on: display)
            }
        }

        // Layouts follow the saved tile order. Windows the workspace does not know stay put and join at the end.
        for display in displays where current.targets.values.contains(display.key) {
            var layout = Layout<CGWindowID>()
            for (d, saved) in current.workspace.displays.enumerated() where current.targets[d] == display.key {
                let placed = current.placed[d] ?? [:]
                if let tree = saved.tree?.compactMap({ id in saved.windows.firstIndex { $0.id == id }.flatMap { placed[$0] } }) {
                    if layout.root == nil { layout = Layout(root: tree) } else { tree.ids.forEach { layout.insert($0, in: display.usable) } }
                }
            }
            for window in members[display.key] ?? [] where !taken.contains(window.id) { layout.insert(window.id, in: display.usable) }
            spaces[display.key] = SpaceState(layout: layout, tiled: true)
        }
        open.forEach { owners[$0.id] = $0.pid }

        let missing = current.workspace.displays.enumerated().flatMap { d, saved in
            saved.windows.enumerated().filter { current.placed[d]?[$0.offset] == nil }.map(\.element.appName)
        }
        if missing.isEmpty {
            reload = nil
        } else if Date() > current.deadline {
            reload = nil
            onIncompleteReload(current.workspace.name, Array(Set(missing)).sorted())
        } else {
            reload = current
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                if self?.reload != nil { self?.scheduleSync(settle: false) }
            }
        }
        return true
    }

    // MARK: Moving windows

    private func activeDisplay(_ displays: [Display]) -> Display? {
        if let frame = WindowSystem.focusedWindow()?.frame { return displays.owning(frame) }
        let mouse = CGEvent(source: nil)?.location ?? .zero
        return displays.first { $0.full.contains(mouse) } ?? displays.first
    }

    private var animates: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Moves a window over a quarter of a second, then places it properly. Anything else that places the window takes over.
    private func glide(_ window: Window, to frame: CGRect, on display: Display, animated: Bool = true, then: @escaping (_ arrived: Bool) -> Void) {
        guard animated, animates, let start = window.element.frame, start != frame else {
            place([window.id: frame], [window], on: display)
            return then(true)
        }
        placements[window.id, default: 0] += 1
        let turn = placements[window.id], duration = 0.26
        var began: TimeInterval?
        let app = AXUIElement.app(window.pid), enhanced = "AXEnhancedUserInterface"
        let wasEnhanced = app.value(enhanced) == true
        if wasEnhanced { app.set(enhanced, kCFBooleanFalse) }

        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self, self.placements[window.id] == turn else {
                timer.invalidate()
                if wasEnhanced { app.set(enhanced, kCFBooleanTrue) }
                return then(false)
            }
            // Goes by the clock, so an app that is slow to resize skips steps instead of dragging on.
            let now = CACurrentMediaTime()
            began = began ?? now
            let time = min((now - began!) / duration, 1)
            guard time < 1 else {
                timer.invalidate()
                self.place([window.id: frame], [window], on: display)
                if wasEnhanced { app.set(enhanced, kCFBooleanTrue) }
                return then(true)
            }
            let step = start.moved(towards: frame, by: 1 - pow(1 - time, 3))
            window.element.setOrigin(step.origin)
            window.element.setSize(step.size)
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func place(_ frames: [CGWindowID: CGRect], _ windows: [Window], on display: Display) {
        var settled: [(Window, CGRect, CGRect)] = []
        for window in windows {
            guard let frame = frames[window.id] else { continue }
            WindowSystem.setFrame(frame, of: window, within: display.usable)
            placements[window.id, default: 0] += 1
            if let actual = window.element.frame { settled.append((window, frame, actual)) }
        }
        guard !settled.isEmpty else { return }
        let placed = placements
        // Apps that have just opened a window sometimes put it back where they remember it. Correct that once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            for (window, frame, actual) in settled where self?.placements[window.id] == placed[window.id] && window.element.frame != actual {
                WindowSystem.setFrame(frame, of: window, within: display.usable)
            }
        }
    }
}
