import AppKit
import SwiftUI
import TileCore

/// Keeps one layout per Space and moves windows only when you ask.
/// Windows are never held in place: once resized, they are free until you retile.
final class Tiler {
    /// A workspace being reloaded. Apps may still be opening their windows.
    private struct Reload {
        let workspace: Workspace
        /// Saved display index → the Space it is being placed on.
        let targets: [Int: SpaceKey]
        var placed: [Int: [Int: CGWindowID]] = [:]
        /// Apps already asked again for a window, so none of them opens a pile.
        var askedAgain: Set<String> = []
        let began = Date()
        var deadline: Date { began.addingTimeInterval(20) }
    }

    var config = Config() {
        didSet {
            if let focus = focusing, let display = Display.all().owning(focus.frame), oldValue.focusFrame(in: display.usable) != config.focusFrame(in: display.usable) {
                placeFocused(focus.window, on: display)
            }
            dimmer.opacity = config.dimAmount
            if config.dimOtherWindows != oldValue.dimOtherWindows { updateDimming() }
            scratch.config = config
        }
    }

    /// One window centred on its own, and what it takes to put everything back.
    private struct Focus {
        let window: Window
        /// Where the window was before.
        let frame: CGRect
        let hiddenApps: [pid_t]
        /// The app's other windows, tucked past a corner of the screen, or minimized if there is no free corner.
        let siblings: [Window]
        /// Every window from front to back, as they were before.
        let order: [CGWindowID]
        /// It can only lose the keyboard once it has had it.
        var wasActive: Bool
        let began = Date()
        let id = UUID()
    }

    /// Focus ended, but hidden windows take a moment to come back.
    private struct Returning {
        let focus: Focus
        let windows: Set<CGWindowID>
        /// Whether switching to something else ended it. That stays in front then, rather than the window.
        let movedOn: Bool
        /// When the windows were told to come back. Nil until the curtain is down.
        var restored: Date?
        var then: () -> Void = {}
    }

    var isFocusing: Bool { focusing != nil }
    private(set) lazy var scratch = Scratch { [weak self] in self?.place($0, $1, on: $2) }
    var onFocusChange: () -> Void = {}

    /// Called often, whenever windows open, close, move or change tiles.
    var onLayoutChange: () -> Void = {}

    /// Told which apps could not be placed when a reload finishes incomplete.
    var onIncompleteReload: (_ workspace: String, _ reasons: [String]) -> Void = { _, _ in }

    private var layouts: [SpaceKey: TileCore.Layout<CGWindowID>] = [:]
    /// The style each Space was last retiled in.
    private var styles: [SpaceKey: TilingStyle] = [:]
    /// Where each window was when it turned up or was last tiled, to tell which ones you moved since.
    private var resting: [CGWindowID: Rest] = [:]
    /// Some windows can't get as small as their tile.
    private struct Rest { let frame: CGRect, tile: CGRect }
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
    /// Behind the focused window for as long as Focus is on.
    private let stage = Backdrop(color: NSColor(Style.stage))
    /// In front of everything while windows change places.
    private let curtain = Curtain(color: NSColor(Style.stage))
    /// In front of the curtain, playing the focused window while the real one changes size.
    private let standIn = StandIn()
    private let dimmer = Backdrop(color: .black, spaces: .canJoinAllSpaces)
    private var observer: WindowObserver?
    private var pendingSync: DispatchWorkItem?

    func start() {
        observer = WindowObserver(onChange: { [weak self] in
            self?.updateDimming() // right away, so it keeps up with you
            self?.scratch.update()
            self?.scheduleSync()
        }, onMove: { [weak self] in self?.onLayoutChange() })
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if let window = self.focusing?.window { self.stage.rebuild(behind: window.id) }
            if let id = self.currentWindow { self.dimmer.rebuild(behind: id) }
            self.scratch.displaysChanged()
            self.scheduleSync()
        }
        StandIn.warmUp()
        rescueTuckedWindows()
        updateDimming()
        sync()
    }

    // MARK: Commands

    /// Puts every window on the active Space back in a tile. A window dragged onto another tile takes it.
    @discardableResult
    func retile() -> Bool {
        if scratch.isOpen { scratch.tile(); return true }
        if leavingFocus(then: { [weak self] in self?.retile() }) { return true }
        reload = nil
        let (snapshot, displays) = sync(moving: false)
        guard let display = activeDisplay(displays), !Spaces.isFullScreen(display.space), let layout = layouts[display.key] else { return false }
        tile(arranged(layout, snapshot.windows, on: display, config.tilingStyle), snapshot.windows, on: display)
        return true
    }

    /// The layout once windows have traded places with the ones they were dropped on.
    private func arranged(_ layout: TileCore.Layout<CGWindowID>, _ windows: [Window], on display: Display, _ style: TilingStyle) -> TileCore.Layout<CGWindowID> {
        var layout = layout, windows = windows.filter { layout.ids.contains($0.id) }, main: CGWindowID?
        if style != .split, styles[display.key] == style {
            // The order says who goes where, and only windows you moved can change it. A new window
            // stays next to the one you were using, instead of taking the main tile by opening over it.
            windows.removeAll { resting[$0.id]?.frame.centre == $0.frame.centre }
        } else if style.hasMain, let first = layout.ids.first, let tile = layout.frames(in: display.usable, gap: config.gap, style: style)[first] {
            // The first time, the window you're using gets the main tile, unless one already fills it.
            main = windows.first { $0.frame.isClose(to: tile) }?.id ?? focus.first(where: layout.ids.contains)
        }
        layout.adopt(centres: Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0.frame.centre) }), in: display.usable, style: style, main: main)
        return layout
    }

    private func tile(_ layout: TileCore.Layout<CGWindowID>, _ windows: [Window], on display: Display) {
        layouts[display.key] = layout
        styles[display.key] = config.tilingStyle
        settle(layout.frames(in: display.usable, gap: config.gap, style: config.tilingStyle), windows, on: display)
    }

    private func settle(_ tiles: [CGWindowID: CGRect], _ windows: [Window], on display: Display) {
        for (id, frame) in place(tiles, windows, on: display) { resting[id] = Rest(frame: frame, tile: tiles[id]!) }
    }

    /// Two windows trade places, on screen and in the tiling. Nothing else moves.
    /// Returns false if either has gone, or during Focus.
    func swap(_ a: CGWindowID, _ b: CGWindowID) -> Bool {
        guard focusing == nil, returning == nil else { return false }
        let (snapshot, displays) = sync(moving: false)
        guard let first = snapshot.windows.first(where: { $0.id == a }), let second = snapshot.windows.first(where: { $0.id == b }),
              let here = displays.owning(first.frame), let there = displays.owning(second.frame) else { return false }
        reload = nil
        for key in layouts.keys { layouts[key]?.swap(a, b) } // on two displays, each takes the other's tile
        func spot(_ window: Window) -> CGRect {
            resting[window.id].flatMap { $0.frame == window.frame ? $0.tile : nil } ?? window.frame
        }
        let from = spot(first), to = spot(second)
        settle([a: to], [first], on: there)
        settle([b: from], [second], on: here)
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

    /// Where windows would go on retiling now in each style, as fractions of their display.
    func retilePreviews() -> [TilingStyle: [Int: CGRect]] {
        let windows = WindowSystem.snapshot().windows, displays = Display.all()
        return Dictionary(uniqueKeysWithValues: TilingStyle.allCases.map { style in
            (style, displays.reduce(into: [:]) { result, display in
                guard let layout = layouts[display.key] else { return }
                let frames = arranged(layout, windows, on: display, style).frames(in: display.usable, gap: config.gap, style: style)
                for (id, frame) in frames { result[Int(id)] = frame.relative(to: display.usable) }
            })
        })
    }

    /// Where Restore would put a window.
    func restorePreview(_ id: CGWindowID) -> CGRect? {
        beforeMove[id].flatMap { frame in Display.all().owning(frame).map { frame.relative(to: $0.usable) } }
    }

    private func describe(_ snapshot: WindowSystem.Snapshot, _ displays: [Display]) -> [SavedDisplay] {
        let away = Set(focusing?.siblings.map(\.id) ?? [])
        return displays.compactMap { display -> SavedDisplay? in
            guard let layout = layouts[display.key] else { return nil }
            let windows = snapshot.windows.filter { layout.ids.contains($0.id) && !away.contains($0.id) }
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
            guard let tree = edit.trees[display.id], var layout = layouts[display.key] else { continue }
            let open = Set(snapshot.windows.map(\.id)), old = layout.ids
            layout = Layout(root: tree.compactMap { CGWindowID(exactly: $0).flatMap { open.contains($0) ? $0 : nil } })
            // A window can only be in one tree, and one left out keeps a place at the end.
            for other in displays where other.key != display.key { layout.ids.forEach { layouts[other.key]?.remove($0) } }
            for id in old where edit.moves[Int(id)].map({ $0.displayID == display.id }) ?? true { layout.insert(id, in: display.usable) }
            tile(layout, snapshot.windows, on: display)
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
        // Scratch apps have a place of their own now, even if they were saved here before.
        var workspace = workspace
        for i in workspace.displays.indices { workspace.displays[i].windows.removeAll { config.scratchApps.contains($0.bundleID) } }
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
                WindowSystem.open(bundleID); continue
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
            // reopening would switch you there. It gets a new one here instead, from askAgain.
            if windows.isEmpty && !hasWindowsElsewhere(app) { WindowSystem.open(bundleID) }
        }
    }

    /// Gives apps that still have no window here a second push. One that started without showing a window is asked
    /// to reopen. One with too few windows here, or with its windows on another Space, opens new ones.
    private func askAgain(_ missing: [String: [SavedWindow]], for current: inout Reload) {
        for (bundleID, saved) in missing where !current.askedAgain.contains(bundleID) {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first, app.isFinishedLaunching,
                  let here = WindowSystem.standardWindows(of: app)?.count else { continue }
            let isEmpty = here == 0 && !hasWindowsElsewhere(app), started = app.launchDate ?? .distantPast
            // Leave time for its own windows to turn up, or there would be one too many.
            guard Date().timeIntervalSince(max(current.began, started)) > (isEmpty || started > current.began ? 5 : 2) else { continue }

            current.askedAgain.insert(bundleID)
            if isEmpty { WindowSystem.open(bundleID); continue }
            let total = current.workspace.displays.flatMap(\.windows).filter { $0.bundleID == bundleID }.count
            guard here < total, let command = WindowSystem.newWindowCommand(of: app) else { continue }
            for _ in 0..<min(saved.count, total - here) { AXUIElementPerformAction(command, kAXPressAction as CFString) }
        }
    }

    /// Why an app's windows didn't all come back, in a sentence.
    private func reason(_ bundleID: String, _ saved: [SavedWindow], in workspace: Workspace) -> String {
        let name = saved[0].appName
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            let isInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
            return isInstalled ? "\(name) didn’t start." : "\(name) isn’t installed."
        }
        guard let here = WindowSystem.standardWindows(of: app)?.count else { return "\(name) isn’t responding." }
        let total = workspace.displays.flatMap(\.windows).filter { $0.bundleID == bundleID }.count
        if here >= total { return "\(name) has a window here that can’t be moved or resized." }
        if here > 0 { return "\(name) opened only \(here) of \(total) windows." }
        guard hasWindowsElsewhere(app) else { return "\(name) is open, but didn’t show a window." }
        return WindowSystem.newWindowCommand(of: app) == nil
            ? "\(name) is on another space, and has no New Window command to open one here."
            : "\(name) is on another space, and didn’t open a new window here."
    }

    /// Ignores windows that show on several Spaces at once. Those are an app's helpers, not something you opened.
    private func hasWindowsElsewhere(_ app: NSRunningApplication) -> Bool {
        let showing = Set(Display.all().map(\.space))
        return WindowSystem.windowList(.optionAll).contains { window in
            guard window.pid == app.processIdentifier else { return false }
            let on = Spaces.containing(window.id)
            return on.count == 1 && on.isDisjoint(with: showing)
        }
    }

    /// Switches to a window.
    func activate(_ id: CGWindowID) {
        guard let window = WindowSystem.snapshot().windows.first(where: { $0.id == id }) else { return }
        window.element.set(kAXMainAttribute, kCFBooleanTrue)
        AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: window.pid)?.activate()
    }

    /// Windows from front to back.
    var stacking: [Int] { WindowSystem.windowList(.optionOnScreenOnly).map { Int($0.id) } }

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

    // MARK: Dimming

    /// Shows an amount without saving it, while you drag the slider.
    func previewDimming(_ amount: CGFloat) { dimmer.opacity = amount }

    /// Keeps the dimming right behind the window in use.
    private func updateDimming() {
        // Focus has its own stage, and the scratch screen its own backdrop.
        guard observer != nil, config.dimOtherWindows, !scratch.isOpen, focusing == nil, returning == nil else { return dimmer.hide(duration: 0.2) }
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        if let window = WindowSystem.focusedWindow(), let id = window.windowID, window.value("AXFullScreen") != true {
            dimmer.show(behind: id, duration: 0.2)
        } else if WindowSystem.manages(front) {
            dimmer.hide(duration: 0.2) // the desktop, or an app without windows
        } else if let id = currentWindow {
            dimmer.show(behind: id, duration: 0.2) // Retile itself, or something like Spotlight: leave it where it was
        }
    }

    // MARK: Scratch screen

    /// Brings the scratch screen up over everything, or puts it away. Returns false where it can't show.
    func toggleScratch() -> Bool {
        if scratch.isOpen { scratch.close(); return true }
        // Other apps' windows can't join a full-screen Space.
        guard let display = activeDisplay(Display.all()), !Spaces.isFullScreen(display.space) else { return false }
        scratch.open(on: display)
        updateDimming()
        return true
    }

    /// Its windows may have changed, so watch the new ones too.
    func followScratch() { scheduleSync() }

    // MARK: Focus

    /// Centres the current window, or fills the screen with it, and hides the rest, or puts everything back.
    /// Returns false when there is no window to focus on.
    @discardableResult
    func toggleFocus(on id: CGWindowID? = nil) -> Bool {
        if leavingScratch(then: { [weak self] in self?.toggleFocus(on: id) }) { return true }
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
        // Hiding works on whole apps, so the app's own other windows are tucked away instead.
        let siblings = snapshot.windows.filter { $0.pid == window.pid && $0.id != window.id }
        focusing = Focus(window: window, frame: window.frame, hiddenApps: Array(apps), siblings: siblings,
                         order: WindowSystem.windowList(.optionOnScreenOnly).map(\.id),
                         wasActive: NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid)

        if id != nil {
            NSRunningApplication(processIdentifier: window.pid)?.activate()
            window.element.set(kAXMainAttribute, kCFBooleanTrue)
            AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        }
        // The stand-in glides over while the curtain covers everything else, and the real changes happen behind it.
        let turn = focusing!.id
        let arrange = { [weak self] in
            guard let self, let focus = self.focusing, focus.id == turn else { return }
            // You may have switched away already. Hiding what you switched to would bring you back.
            if focus.wasActive, self.hasMovedOn(from: window) { return self.endFocus(movedOn: true) }
            self.stage.show(behind: window.id, duration: 0)
            self.placeFocused(window, on: display)
            if let actual = window.element.frame { self.standIn.aim(at: actual) }
            siblings.forEach { Self.tuckAway($0, displays) }
            apps.forEach { WindowSystem.setHidden(true, $0) }
            self.revealFocus(turn, whenGone: apps)
        }
        if animates {
            standIn.begin(window, from: window.frame, to: config.focusFrame(in: display.usable), on: display) { [weak self] in
                guard self?.focusing?.id == turn else { return }
                // Out of sight, or it would be seen staying behind. It can change size straight away there,
                // so the stand-in shows how it will look before it arrives.
                if Self.slipAway(window, displays), let size = self?.config.focusFrame(in: display.usable).size {
                    window.element.setSize(size)
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.redraw) { [weak self] in
                        if self?.focusing?.id == turn { self?.standIn.refresh() }
                    }
                }
                self?.curtain.lower(over: 0.22, then: arrange)
            }
        } else {
            arrange()
        }
        updateDimming()
        onFocusChange()
        onLayoutChange()
        return true
    }

    /// Puts everything back at once, even halfway through a transition. Quitting must never leave windows hidden.
    func restoreNow() {
        guard let focus = focusing ?? returning?.focus else { return }
        focusing = focus
        endFocus(animated: false)
    }

    private func placeFocused(_ window: Window, on display: Display) {
        place([window.id: config.focusFrame(in: display.usable)], [window], on: display)
        // A window that can't be that size still belongs in the middle.
        if let actual = window.element.frame, actual.size != config.focusFrame(in: display.usable).size {
            window.element.setOrigin(actual.centred(in: display.usable).origin)
            placements[window.id, default: 0] += 1
        }
    }

    /// Time for an app to redraw at its new size before anyone sees it.
    private static let redraw = 0.08

    /// Raises the curtain once everything else has gone.
    private func revealFocus(_ turn: UUID, whenGone apps: Set<pid_t>, since start: Date = Date()) {
        guard let window = focusing?.window, focusing?.id == turn else { return }
        let waited = Date().timeIntervalSince(start)
        let isBusy = WindowSystem.windowList(.optionOnScreenOnly).contains { apps.contains($0.pid) }
        guard waited > Self.redraw, !isBusy || waited > 0.8 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.revealFocus(turn, whenGone: apps, since: start) }
            return
        }
        stage.keep(behind: window.id)
        standIn.land { [weak self] in self?.curtain.raise(over: 0) } // the stage behind the window looks the same
    }

    private static func tuckAway(_ window: Window, _ displays: [Display]) {
        if !slipAway(window, displays) { window.element.set(kAXMinimizedAttribute, kCFBooleanTrue) }
    }

    /// Leaves one point of the window on screen, which macOS insists on, at a bottom corner with no display beyond it.
    /// Returns false if there is no such corner.
    @discardableResult
    private static func slipAway(_ window: Window, _ displays: [Display]) -> Bool {
        guard let display = displays.owning(window.frame), let width = window.element.frame?.width else { return false }
        let area = display.full, below = area.maxY - 1
        func isFree(_ x: CGFloat) -> Bool { !displays.contains { $0.full.contains(CGPoint(x: x, y: area.maxY - 20)) } }
        if isFree(area.maxX + 20) {
            window.element.setOrigin(CGPoint(x: area.maxX - 1, y: below))
        } else if isFree(area.minX - 20) {
            window.element.setOrigin(CGPoint(x: area.minX - width + 1, y: below))
        } else {
            return false
        }
        return true
    }

    /// If Retile was killed during Focus, brings back windows it had tucked away.
    private func rescueTuckedWindows() {
        for window in WindowSystem.snapshot().windows {
            guard let display = Display.all().owning(window.frame), window.frame.minX >= display.full.maxX - 2 || window.frame.maxX <= display.full.minX + 2 else { continue }
            window.element.setOrigin(window.frame.centred(in: display.usable).origin)
        }
    }

    func endFocus(animated: Bool = true, movedOn: Bool = false, then: @escaping () -> Void = {}) {
        guard let focus = focusing else { return }
        focusing = nil
        let isMinimized = focus.window.element.value(kAXMinimizedAttribute) == true
        // Once you've moved on, a window gliding back would only be in the way.
        let smooth = animated && animates && !movedOn && !isMinimized && focus.window.element.frame != nil

        let expected = Set(layouts.values.flatMap(\.ids)).filter { id in owners[id].map { focus.hiddenApps.contains($0) } == true }
        returning = Returning(focus: focus, windows: expected, movedOn: movedOn, then: then)

        let restore = { [weak self] in
            guard let self, self.returning?.focus.id == focus.id, self.returning?.restored == nil else { return }
            // Only the ones that are: an app that isn't hidden would come to the front instead.
            focus.hiddenApps.filter { AXUIElement.app($0).value(kAXHiddenAttribute) == true }.forEach { WindowSystem.setHidden(false, $0) }
            for window in focus.siblings {
                if window.element.value(kAXMinimizedAttribute) == true { window.element.set(kAXMinimizedAttribute, kCFBooleanFalse) }
                window.element.setOrigin(window.frame.origin)
            }
            if let display = Display.all().owning(focus.frame) { self.place([focus.window.id: focus.frame], [focus.window], on: display) }
            // It has its size back. It stays out of sight until the stand-in reaches its place.
            if smooth {
                Self.slipAway(focus.window, Display.all())
                self.placements[focus.window.id, default: 0] += 1
            }
            self.stage.hide(duration: smooth || !animated ? 0 : 0.3)
            if !smooth { self.standIn.remove(); self.curtain.raise(over: 0) }
            self.returning?.restored = Date()
            self.waitForReturn()
        }
        updateDimming()
        onFocusChange()
        guard smooth, let now = focus.window.element.frame, let display = Display.all().owning(focus.frame) else { return restore() }
        standIn.begin(focus.window, from: now, to: focus.frame, on: display) { [weak self] in
            // Only the stage is showing, so the curtain can drop unnoticed. If it's halfway down already, it carries on.
            if self?.returning?.focus.id == focus.id { self?.curtain.lower(over: 0, then: restore) }
        }
    }

    /// Leaves tiling paused until the windows are back, so their tiles are still theirs.
    private func waitForReturn() {
        guard let current = returning, let restored = current.restored else { return }
        let window = current.focus.window, waited = Date().timeIntervalSince(restored), late = waited > 1.5
        let onScreen = Set(WindowSystem.windowList(.optionOnScreenOnly).map(\.id))
        guard current.windows.isSubset(of: onScreen) && (waited > Self.redraw || current.movedOn) || late else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.waitForReturn() }
            return
        }

        restoreOrder(current)
        standIn.refresh()
        curtain.raise(over: 0.3)
        standIn.land { [weak self] in
            guard let self, let returning = self.returning, returning.focus.id == current.focus.id else { return }
            if window.element.frame?.origin != current.focus.frame.origin { window.element.setOrigin(current.focus.frame.origin) }
            self.finishReturn(returning)
        }
    }

    /// Unhidden apps land on top. Puts the window in use, and any of its app's that were in front of them, back there.
    /// If you moved on, what you're using now goes in front of that.
    private func restoreOrder(_ current: Returning) {
        let next = current.movedOn ? windowsInUse() : []
        defer { next.forEach { AXUIElementPerformAction($0, kAXRaiseAction as CFString) } }
        let order = current.focus.order, window = current.focus.window
        func place(_ id: CGWindowID) -> Int { order.firstIndex(of: id) ?? order.count }
        let highest = current.windows.map(place).min() ?? order.count
        let ahead = current.focus.siblings.filter { place($0.id) < highest }.sorted { place($0.id) > place($1.id) }
        for one in ahead + [window] where one.element.value(kAXMinimizedAttribute) == false {
            AXUIElementPerformAction(one.element, kAXRaiseAction as CFString)
        }
    }

    /// The app in front's windows, from back to front, ending with the one that has the keyboard.
    private func windowsInUse() -> [AXUIElement] {
        guard let app = NSWorkspace.shared.frontmostApplication, let focused = WindowSystem.focusedWindow(), let id = focused.windowID else { return [] }
        let order = WindowSystem.windowList(.optionOnScreenOnly).filter { $0.pid == app.processIdentifier && $0.id != id }.map(\.id)
        // Switching apps brings all of its windows forward. Picking another window of the same app doesn't.
        let others = app.processIdentifier == returning?.focus.window.pid ? [] : WindowSystem.windows(of: app, Set(order)) ?? []
        return others.sorted { order.firstIndex(of: $0.id)! > order.firstIndex(of: $1.id)! }.map(\.element) + [focused]
    }

    private func finishReturn(_ current: Returning) {
        if current.movedOn {
            // Something that took its time may have landed on top.
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if WindowSystem.windowList(.optionOnScreenOnly).first?.pid != front { restoreOrder(current) }
            returning = nil
            updateDimming()
            sync()
            return current.then()
        }
        let window = current.focus.window
        // An app that was told to hide and show again in quick succession can take over.
        if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, current.focus.hiddenApps.contains(front) {
            NSRunningApplication(processIdentifier: window.pid)?.activate()
        }
        let ours = current.windows.union([window.id])
        if WindowSystem.windowList(.optionOnScreenOnly).first(where: { ours.contains($0.id) })?.id != window.id { restoreOrder(current) }
        returning = nil
        defer { updateDimming() }
        // Make the window you were using current again.
        // Skip it if you minimized it or moved on: raising would bring it back.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid,
           window.element.value(kAXMinimizedAttribute) == false {
            window.element.set(kAXMainAttribute, kCFBooleanTrue)
            AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        }
        sync()
        current.then()
    }

    /// Puts the scratch screen away, then runs `action` on the windows behind it.
    private func leavingScratch(then action: @escaping () -> Void) -> Bool {
        guard scratch.isOpen else { return false }
        scratch.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: action) // the app you were in takes a moment to come back
        return true
    }

    /// Runs `action` once Focus is over and the windows are back. Returns false if there is nothing to wait for.
    private func leavingFocus(then action: @escaping () -> Void) -> Bool {
        if leavingScratch(then: action) { return true }
        if focusing != nil { endFocus(then: action); return true }
        if returning != nil { returning!.then = action; return true }
        return false
    }

    /// Closing, minimizing or hiding the focused window ends Focus, so you are never left with an empty screen.
    /// So does switching to anything else.
    private func checkFocus() {
        guard let window = focusing?.window else { return }
        let exists = WindowSystem.windowList(.optionAll).contains { $0.id == window.id }
        let hidden = NSRunningApplication(processIdentifier: window.pid)?.isHidden ?? true
        if !exists || hidden || window.element.windowID == nil || window.element.value(kAXMinimizedAttribute) == true { return endFocus() }

        if hasMovedOn(from: window) {
            // Apps can trade places for a moment while they are being hidden.
            if focusing!.wasActive, Date().timeIntervalSince(focusing!.began) > 0.5 { endFocus(movedOn: true) }
        } else if NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid {
            focusing!.wasActive = true
        }
    }

    /// Whether another app is in use, or another window of the same app. Retile's own windows and things like Spotlight
    /// don't count. Neither do apps on the scratch screen while it's open, nor ones that are being hidden.
    private func hasMovedOn(from window: Window) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, WindowSystem.manages(front), !front.isHidden,
              !(scratch.isOpen && scratch.contains(front)) else { return false }
        guard front.processIdentifier == window.pid else { return true }
        // A dialog belongs to the window. Open and Save say they're ordinary windows, but have no close button.
        guard let next = WindowSystem.focusedWindow(), next.windowID != window.id, next.value(kAXSubroleAttribute) == kAXStandardWindowSubrole,
              next.value(kAXCloseButtonAttribute, as: AXUIElement.self) != nil else { return false }
        // If the window left the screen, it's behind another of its tabs.
        return WindowSystem.windowList(.optionOnScreenOnly).contains { $0.id == window.id }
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
        observer?.watchForClose(snapshot.windows + scratch.windows)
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

        for display in displays where !Spaces.isFullScreen(display.space) {
            let windows = members[display.key] ?? [], isNew = layouts[display.key] == nil
            var layout = layouts[display.key] ?? Layout()
            let kept = layout.ids.filter(snapshot.unanswered.contains).map { Layout.Member(id: $0, pid: owners[$0] ?? 0) }
            layout.reconcile(with: windows.map { .init(id: $0.id, pid: $0.pid) } + kept, owners: owners, focus: focus, in: display.usable)
            if isNew {
                let centres = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0.frame.centre) })
                layout.adopt(centres: centres, in: display.usable, style: config.tilingStyle)
            }
            layouts[display.key] = layout
        }
        for window in snapshot.windows {
            owners[window.id] = window.pid
            if resting[window.id] == nil { resting[window.id] = Rest(frame: window.frame, tile: window.frame) }
        }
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
            layouts[display.key] = layout
            styles[display.key] = nil // the workspace may have been saved in another one
        }
        open.forEach { owners[$0.id] = $0.pid }

        let missing = Dictionary(grouping: current.workspace.displays.enumerated().flatMap { d, saved in
            saved.windows.enumerated().filter { current.placed[d]?[$0.offset] == nil }.map(\.element)
        }, by: \.bundleID)
        if missing.isEmpty {
            reload = nil
        } else if Date() > current.deadline {
            reload = nil
            onIncompleteReload(current.workspace.name, missing.map { reason($0.key, $0.value, in: current.workspace) }.sorted())
        } else {
            // New windows open on the Space you are looking at, so only while that is the one being reloaded.
            if Set(displays.map(\.key)).isSuperset(of: current.targets.values) { askAgain(missing, for: &current) }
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

    /// Returns where the windows ended up, which can differ for ones that limit their size.
    @discardableResult
    private func place(_ frames: [CGWindowID: CGRect], _ windows: [Window], on display: Display) -> [CGWindowID: CGRect] {
        var settled: [(Window, CGRect, CGRect)] = []
        for window in windows {
            guard let frame = frames[window.id] else { continue }
            WindowSystem.setFrame(frame, of: window, within: display.usable)
            placements[window.id, default: 0] += 1
            if let actual = window.element.frame { settled.append((window, frame, actual)) }
        }
        guard !settled.isEmpty else { return [:] }
        let placed = placements
        // Apps that have just opened a window sometimes put it back where they remember it. Correct that once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            for (window, frame, actual) in settled where self?.placements[window.id] == placed[window.id] && window.element.frame != actual {
                WindowSystem.setFrame(frame, of: window, within: display.usable)
            }
        }
        return Dictionary(uniqueKeysWithValues: settled.map { ($0.0.id, $0.2) })
    }
}

private extension CGRect {
    /// Some apps, such as terminals, only come in steps of a few points.
    func isClose(to other: CGRect) -> Bool {
        [minX - other.minX, minY - other.minY, maxX - other.maxX, maxY - other.maxY].allSatisfy { abs($0) < 24 }
    }
}
