import AppKit
import TileCore

/// Keeps one layout per Space and moves windows only when that layout changes.
/// Windows are never held in place: once resized, they are free until their own tile changes or you retile.
final class Tiler {
    static let gap: CGFloat = 8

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

    var automatic: Bool {
        get { Defaults.shared.object(forKey: "automatic") as? Bool ?? true }
        set {
            Defaults.shared.set(newValue, forKey: "automatic")
            if newValue { retile() }
        }
    }

    /// Told which apps could not be placed when a reload finishes incomplete.
    var onIncompleteReload: (_ workspace: String, _ apps: [String]) -> Void = { _, _ in }

    private var spaces: [SpaceKey: SpaceState] = [:]
    private var owners: [CGWindowID: pid_t] = [:]
    private var focus: [CGWindowID] = []
    private var reload: Reload?
    private var observer: WindowObserver?
    private var pendingSync: DispatchWorkItem?

    func start() {
        observer = WindowObserver { [weak self] in self?.scheduleSync() }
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
        reload = nil
        let (snapshot, displays) = sync(moving: false)
        guard let display = activeDisplay(displays), !Spaces.isFullScreen(display.space), var state = spaces[display.key] else { return false }
        let windows = snapshot.windows.filter { state.layout.ids.contains($0.id) }
        state.layout.adopt(centres: Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0.frame.centre) }), in: display.usable)
        state.tiled = true
        spaces[display.key] = state
        place(state.layout.frames(in: display.usable, gap: Self.gap), windows, on: display)
        return true
    }

    func capture(name: String) -> Workspace {
        let (snapshot, displays) = sync(moving: false)
        let saved = displays.compactMap { display -> SavedDisplay? in
            guard let layout = spaces[display.key]?.layout else { return nil }
            let windows = snapshot.windows.filter { layout.ids.contains($0.id) }
            guard !windows.isEmpty else { return nil }
            let index = Dictionary(uniqueKeysWithValues: windows.enumerated().map { ($1.id, $0) })
            return SavedDisplay(
                displayID: display.id,
                windows: windows.map {
                    SavedWindow(bundleID: $0.bundleID, appName: $0.appName, title: $0.title, frame: $0.frame.relative(to: display.usable))
                },
                tree: layout.root?.compactMap { index[$0] })
        }
        return Workspace(name: name, displays: saved)
    }

    func reload(_ workspace: Workspace) {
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
        defer { noteFocus() }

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
            guard moving, automatic else { state.tiled = false; continue }
            guard !opened.isEmpty || !closed.isEmpty else { continue }

            let frames = state.layout.frames(in: display.usable, gap: Self.gap)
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
                if let tree = saved.tree?.compactMap({ placed[$0] }) {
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

    private func place(_ frames: [CGWindowID: CGRect], _ windows: [Window], on display: Display) {
        var settled: [(Window, CGRect, CGRect)] = []
        for window in windows {
            guard let frame = frames[window.id] else { continue }
            WindowSystem.setFrame(frame, of: window, within: display.usable)
            if let actual = window.element.frame { settled.append((window, frame, actual)) }
        }
        guard !settled.isEmpty else { return }
        // Apps that have just opened a window sometimes put it back where they remember it. Correct that once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            for (window, frame, actual) in settled where window.element.frame != actual {
                WindowSystem.setFrame(frame, of: window, within: display.usable)
            }
        }
    }
}
