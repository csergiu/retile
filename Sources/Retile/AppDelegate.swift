import AppKit
import SwiftUI
import TileCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private let tiler = Tiler()
    private let hotKeys = HotKeys()
    private var folder: SharedFolder!
    /// The layout as last written to layout.json.
    private var lastLayout = CurrentLayout(focus: nil, displays: [])
    private var layoutWrite: DispatchWorkItem?
    /// False while the files are being read for the first time.
    private var isOpen = false
    private var statusItem: NSStatusItem!
    private let model = Model()
    private let popover = NSPopover()
    private var panelClosed = Date.distantPast
    private var guide: NSWindow?
    private var settings: NSWindow?
    private var lastApp: NSRunningApplication?
    private var allowed: Bool { model.allowed }
    private var showingAlert = false
    private var askedForAccess = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try openFolder()
        } catch {
            alert("Couldn’t open Retile’s folder in ~/.config", error.localizedDescription)
            return NSApp.terminate(nil)
        }

        #if DEBUG
        if ProcessInfo.processInfo.environment["RETILE_DARK"] != nil { NSApp.appearance = NSAppearance(named: .darkAqua) }
        #endif
        NSApp.mainMenu = Self.editMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Style.menuBarIcon
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        popover.behavior = .transient
        popover.delegate = self

        lastApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let app, app != .current { self?.lastApp = app }
        }

        tiler.onIncompleteReload = { [weak self] name, reasons in
            self?.alert("Some windows in “\(name)” weren’t reloaded", reasons.joined(separator: "\n"))
        }
        tiler.onFocusChange = { [weak self] in
            guard let self else { return }
            self.model.focusing = self.tiler.isFocusing
            self.statusItem.button?.image = self.tiler.isFocusing ? Style.focusIcon : Style.menuBarIcon
        }
        tiler.scratch.onChange = { [weak self] in
            guard let self else { return }
            self.model.scratching = self.tiler.scratch.isOpen
            self.tiler.followScratch()
        }
        waitForAccess()
        if !Defaults.shared.bool(forKey: "guideSeen") { showGuide() }
    }

    private func waitForAccess() {
        if hasAccess {
            model.allowed = true
            tiler.start()
            registerHotKeys()
            if askedForAccess, guide != nil { showGuide() } // back from System Settings
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.waitForAccess() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        tiler.restoreNow() // never quit with windows hidden
        folder?.remove(.layout) // it only means something while Retile is running
    }

    private var hasAccess: Bool {
        #if DEBUG
        // Shows the no-permission state until this file exists.
        if let file = ProcessInfo.processInfo.environment["RETILE_ACCESS_FILE"], !FileManager.default.fileExists(atPath: file) { return false }
        #endif
        return AXIsProcessTrusted()
    }

    func askForAccess() {
        askedForAccess = true
        // The prompt adds Retile to the list in System Settings, so there is a switch to turn on.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    private func registerHotKeys() {
        guard allowed else { return }
        let keys = model.config.shortcuts
        var shortcuts: [(keys: Shortcut, action: () -> Void)] = [
            (keys.retile, { [weak self] in self?.retile() }),
            (keys.focus, { [weak self] in self?.toggleFocus() }),
            (keys.scratch, { [weak self] in self?.toggleScratch() }),
            (keys.saveWorkspace, { [weak self] in self?.saveWorkspace() }),
        ]
        for (placement, shortcut) in keys.placements {
            shortcuts.append((shortcut, { [weak self] in self?.move(to: placement) }))
        }
        for (number, workspace) in zip(1...9, model.workspaces) {
            shortcuts.append((keys.workspace(number), { [weak self] in self?.tiler.reload(workspace) }))
        }
        hotKeys.set(shortcuts)
    }

    // MARK: Panel

    @objc private func togglePanel() {
        // Clicking the icon while the panel is open closes it before this runs. Don't open it again.
        if popover.isShown || Date().timeIntervalSince(panelClosed) < 0.25 { return popover.close() }
        refresh()
        // A new view each time, so the panel is measured for what it shows now.
        let host = NSHostingController(rootView: Panel(model: model, app: self))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.appearance = NSApp.effectiveAppearance // otherwise it copies the menu bar, which follows the wallpaper
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true) // so a click elsewhere closes it
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Closes the panel, hands focus back to the app you were in, then runs `action`.
    func dismissPanel(refocus: Bool = true, then action: @escaping () -> Void) {
        popover.close()
        if refocus { restoreFocus() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: action)
    }

    func popoverWillClose(_ notification: Notification) { panelClosed = Date() }

    private func restoreFocus() {
        if guide?.isVisible != true && settings?.isVisible != true { lastApp?.activate() }
    }

    private func refresh() {
        syncLoginItem()
        if allowed { showCurrent() }
    }

    /// Puts what is on screen on the panel's wall.
    private func showCurrent() {
        model.current = tiler.capture(name: "").displays
        model.currentWindow = tiler.currentWindow.map(Int.init)
        model.stacking = tiler.stacking
        model.retiled = tiler.retilePreviews()
        model.restored = tiler.currentWindow.flatMap(tiler.restorePreview)
        let active = model.current.first { $0.windows.contains { $0.id == model.currentWindow } }?.displayID
        model.screens = Display.all().map { .init(id: $0.id, size: $0.usable.size, isActive: active == nil || $0.id == active) }
    }

    // MARK: Guide

    /// Starts the guide from its first page, even if it is already open.
    func replayGuide() {
        guide?.close()
        showGuide()
    }

    func showGuide() {
        if guide == nil {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Guide.size),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "Welcome to Retile"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            let content = NSHostingView(rootView: Guide(model: model, app: self))
            content.safeAreaRegions = [] // the stage runs under the title bar
            window.contentView = content
            window.delegate = self
            window.center()
            guide = window
        }
        NSApp.activate(ignoringOtherApps: true)
        guide?.makeKeyAndOrderFront(nil)
    }

    /// Ends the guide by opening the panel, to show where Retile lives.
    func finishGuide() {
        guide?.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.togglePanel() }
    }

    // MARK: Settings

    /// Asks for Screen Recording, which macOS needs before an app can see another app's window.
    func askForPictures() {
        CGRequestScreenCaptureAccess() // adds Retile to the list in System Settings
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    func applicationDidBecomeActive(_ notification: Notification) { model.canShowWindows = StandIn.canShowWindows }

    @objc func showSettings() {
        tiler.scratch.close(refocus: false)
        model.canShowWindows = StandIn.canShowWindows
        syncLoginItem()
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model, app: self)))
            window.title = "Retile Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settings = window
        }
        updateSettingsScreen()
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    /// The Focus size control draws the display it is on.
    private func updateSettingsScreen() {
        if let screen = settings?.screen ?? .main { model.settingsScreen = ScreenShape(screen) }
        #if DEBUG
        // Pretends to be another display, such as 1512x982.
        if let size = ProcessInfo.processInfo.environment["RETILE_SCREEN"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
            model.settingsScreen.size = CGSize(width: size[0], height: size[1])
            model.settingsScreen.usable = CGRect(x: 0, y: 33, width: size[0], height: size[1] - 33)
        }
        #endif
    }

    func windowDidChangeScreen(_ notification: Notification) { updateSettingsScreen() }
    func applicationDidChangeScreenParameters(_ notification: Notification) { updateSettingsScreen() }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === settings {
            settings = nil
            return
        }
        Defaults.shared.set(true, forKey: "guideSeen")
        model.demo = nil
        guide?.contentView = nil
        guide = nil
    }

    /// Never shown, but it makes ⌘C, ⌘V, ⌘W and friends work.
    private static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        window.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        let main = NSMenu()
        for menu in [edit, window] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }

    // MARK: Actions

    func retile() {
        if let demo = model.demo?.retile, guide?.isKeyWindow == true { return demo() }
        if !tiler.retile() { NSSound.beep() } // full-screen Spaces have nothing to tile
    }

    /// Switches to a style and shows it at once.
    func retile(in style: TilingStyle) {
        changeSetting { $0.tilingStyle = style }
        retile()
    }

    func toggleFocus() {
        if let demo = model.demo?.focus, guide?.isKeyWindow == true { return demo() }
        if !tiler.toggleFocus() { NSSound.beep() } // nothing to focus on
    }

    func toggleScratch() {
        if model.config.scratchApps.isEmpty { return showSettings() } // to choose some
        if !tiler.toggleScratch() { NSSound.beep() } // full-screen Spaces have no room for it
    }

    func addScratchApp(_ bundleID: String) {
        guard !model.config.scratchApps.contains(bundleID) else { return }
        changeSetting { $0.scratchApps.append(bundleID) }
    }
    func removeScratchApp(_ bundleID: String) { changeSetting { $0.scratchApps.removeAll { $0 == bundleID } } }
    func setTileScratch(_ on: Bool) { changeSetting { $0.tileScratch = on } }

    /// Open apps that aren't on the scratch screen yet, by name.
    var appsForScratch: [(id: String, name: String)] {
        NSWorkspace.shared.runningApplications.filter { WindowSystem.manages($0) }
            .compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } }
            .filter { !model.config.scratchApps.contains($0.0) }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }

    func chooseScratchApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        addScratchApp(id)
    }

    func move(to placement: Placement) {
        if let demo = model.demo?.move, guide?.isKeyWindow == true { return demo(placement) }
        if !tiler.move(to: placement) { NSSound.beep() }
    }

    /// Moves the window with the panel still open, and updates the wall to match.
    func resize(_ placement: Placement) {
        move(to: placement)
        showCurrent()
    }

    /// Two windows trade places with the panel still open, and the wall shows where they ended up.
    func swap(_ a: Int, _ b: Int) {
        if !tiler.swap(CGWindowID(a), CGWindowID(b)) { NSSound.beep() }
        showCurrent()
    }

    /// Holds a different key with F for Focus.
    func setPowerKey(_ modifier: Shortcut.Modifier) {
        changeSetting {
            let next = Shortcut(modifiers: [modifier], key: $0.shortcuts.focus.key)
            $0.shortcuts.focus = next
            // The same checks as for an edited file, such as whether something else uses it.
            $0 = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode($0))
        }
    }

    func setDimming(_ on: Bool) { changeSetting { $0.dimOtherWindows = on } }
    func setDimAmount(_ amount: CGFloat) { changeSetting { $0.dimAmount = amount } }
    func previewDimming(_ amount: CGFloat) { tiler.previewDimming(amount) }
    func setGap(_ gap: CGFloat) { changeSetting { $0.gap = gap } }
    func setFocusStyle(_ style: Config.FocusStyle) { changeSetting { $0.focusStyle = style } }
    func setFocusSize(width: CGFloat?, height: CGFloat?) {
        changeSetting { $0.focusWidth = width; $0.focusHeight = height }
    }
    func activate(_ id: Int) { tiler.activate(CGWindowID(id)) }

    func setOpenAtLogin(_ on: Bool) {
        changeSetting {
            try LoginItem.set(on)
            $0.openAtLogin = on
        }
    }

    private func changeSetting(_ edit: (inout Config) throws -> Void) {
        do {
            var next = model.config
            try folder.write({ next = model.config; try edit(&next); return next }(), to: .config)
            model.config = next
            tiler.config = next
            registerHotKeys()
        } catch {
            dismissPanel { self.alert("Couldn’t change that setting", FileError.describe(error)) }
        }
    }

    /// Follows a change made in System Settings.
    private func syncLoginItem() {
        guard model.config.openAtLogin != LoginItem.isOn else { return }
        model.config.openAtLogin = LoginItem.isOn
        try? folder.write(model.config, to: .config)
    }

    func reload(_ workspace: Workspace) { tiler.reload(workspace) }

    func saveWorkspace() {
        guard !showingAlert else { return }
        var workspace = tiler.capture(name: "") // before the dialog takes focus
        guard !workspace.displays.isEmpty else {
            return alert("There are no windows to save", "Open the windows you want in this workspace, then save again.")
        }
        guard let name = askForName(title: "Save Workspace", button: "Save", current: "", picture: workspace.displays) else { return }
        workspace.name = name
        if let existing = model.workspaces.first(where: { $0.id == workspace.id }) {
            guard confirm("Replace “\(existing.name)”?", "Its saved layout will be replaced with the current one.", button: "Replace") else { return }
        }
        change { list in
            if let i = list.firstIndex(where: { $0.id == workspace.id }) { list[i] = workspace } else { list.append(workspace) }
        }
    }

    func replace(_ workspace: Workspace) {
        let new = tiler.capture(name: workspace.name)
        guard !new.displays.isEmpty else {
            return alert("There are no windows to save", "“\(workspace.name)” hasn’t changed.")
        }
        change { list in list = list.map { $0.id == workspace.id ? new : $0 } }
    }

    func rename(_ workspace: Workspace) {
        guard let name = askForName(title: "Rename Workspace", button: "Rename", current: workspace.name, picture: workspace.displays) else { return }
        if let other = model.workspaces.first(where: { $0.id == name.lowercased() }), other.id != workspace.id {
            return alert("“\(other.name)” already exists", "Choose a different name.")
        }
        change { list in
            if let i = list.firstIndex(where: { $0.id == workspace.id }) { list[i].name = name }
        }
    }

    func delete(_ workspace: Workspace) {
        guard confirm("Delete “\(workspace.name)”?", "Your windows stay as they are. You can’t undo this.", button: "Delete") else { return }
        change { list in list.removeAll { $0.id == workspace.id } }
    }

    // MARK: Shared files

    /// Reads everything, creating files that aren't there yet, and starts listening for edits.
    private func openFolder() throws {
        folder = try SharedFolder()
        folder.onEdit = { [weak self] in try self?.take($0, $1) }
        folder.onErrors = { [weak self] in self?.model.fileError = $0.map { "\($0.key.rawValue): \($0.value)" }.sorted().first }
        if folder.read(.config) == nil { try folder.write(model.config, to: .config) }
        if folder.read(.workspaces) == nil { try folder.write(model.workspaces, to: .workspaces) }
        folder.start()
        isOpen = true
        syncLoginItem()
        try? folder.write(model.config, to: .config) // spell out settings added since the file was written
        tiler.onLayoutChange = { [weak self] in self?.scheduleLayoutWrite() }
    }

    /// Applies a file someone else changed.
    private func take(_ file: SharedFolder.File, _ data: Data) throws {
        switch file {
        case .config:
            let config = try JSONDecoder().decode(Config.self, from: data)
            if isOpen { try LoginItem.set(config.openAtLogin) }
            model.config = config
            tiler.config = model.config
            registerHotKeys()
        case .workspaces:
            model.workspaces = try decodeWorkspaces(data)
            registerHotKeys()
        case .layout:
            scheduleLayoutWrite(after: 30) // if this edit is refused and abandoned, go back to the truth
            tiler.apply(try JSONDecoder().decode(CurrentLayout.self, from: data).edit(from: lastLayout))
            DispatchQueue.main.async { [weak self] in self?.scheduleLayoutWrite() } // show where windows really ended up
        }
    }

    private func change(_ edit: (inout [Workspace]) -> Void) {
        var next = model.workspaces
        do {
            try folder.write({ next = model.workspaces; edit(&next); return next }(), to: .workspaces)
            model.workspaces = next
        } catch {
            alert("Couldn’t save your workspaces", FileError.describe(error))
        }
        registerHotKeys()
    }

    private func scheduleLayoutWrite(after delay: TimeInterval = 0.4) {
        layoutWrite?.cancel()
        // Leave a refused edit in place long enough to be read and fixed.
        let refused = model.fileError?.hasPrefix(SharedFolder.File.layout.rawValue) == true, wait = refused ? max(delay, 30) : delay
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.allowed else { return }
            if wait > 1 { self.folder.discardError(in: .layout) }
            var now = self.lastLayout
            guard (try? self.folder.write({ now = self.tiler.currentLayout(); return now }(), to: .layout)) != nil else { return }
            // Compare later edits with what is actually in the file, rounding included.
            self.lastLayout = (try? JSONDecoder().decode(CurrentLayout.self, from: readableJSON(now))) ?? now
        }
        layoutWrite = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    func showFiles() { NSWorkspace.shared.activateFileViewerSelecting([folder.url.appending(path: "AGENTS.md")]) }

    func copyAgentPrompt() {
        NSPasteboard.general.clearContents()
        let path = folder.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        NSPasteboard.general.setString("""
            Read \(path)/AGENTS.md. It explains how to change my Retile window layout, workspaces and settings \
            by editing files. Then ask me what I’d like to change.
            """, forType: .string)
    }

    // MARK: Dialogs

    private func run(_ alert: NSAlert) -> Bool {
        guard !showingAlert else { return false }
        showingAlert = true
        defer { showingAlert = false }
        NSApp.activate(ignoringOtherApps: true)
        let accepted = alert.runModal() == .alertFirstButtonReturn
        alert.window.orderOut(nil)
        restoreFocus()
        return accepted
    }

    private func alert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        _ = run(alert)
    }

    private func confirm(_ title: String, _ detail: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return run(alert)
    }

    private func askForName(title: String, button: String, current: String, picture: [SavedDisplay]) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        let field = NameField(string: current, button: alert.buttons[0])
        let image = NSHostingView(rootView: LayoutPicture(displays: picture, height: 130, maxWidth: 230))
        image.frame.size = image.fittingSize
        let stack = NSStackView(views: [image, field])
        stack.orientation = .vertical
        stack.spacing = 12
        field.widthAnchor.constraint(equalToConstant: 230).isActive = true
        stack.frame.size = NSSize(width: 230, height: image.fittingSize.height + 12 + 24)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = field
        return run(alert) ? field.name : nil
    }
}

/// Keeps the dialog's main button off until there is a name.
private final class NameField: NSTextField, NSTextFieldDelegate {
    private weak var button: NSButton?
    var name: String { stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    convenience init(string: String, button: NSButton) {
        self.init(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        self.button = button
        stringValue = string
        placeholderString = "Name"
        setAccessibilityLabel("Name")
        delegate = self
        button.isEnabled = !name.isEmpty
    }

    func controlTextDidChange(_ notification: Notification) { button?.isEnabled = !name.isEmpty }
}
