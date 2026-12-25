import AppKit
import ApplicationServices

/// Reports that something about the open windows changed. It does not say what: the tiler looks for itself.
final class WindowObserver {
    private var observers: [pid_t: AXObserver] = [:]
    private var watched: Set<CGWindowID> = []
    private let onChange: () -> Void
    private let onMove: () -> Void

    init(onChange: @escaping () -> Void, onMove: @escaping () -> Void) {
        self.onChange = onChange
        self.onMove = onMove
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.attach(app) }
        }
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                self?.observers[app.processIdentifier] = nil
            }
            self?.onChange()
        }
        for name in [NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.onChange() }
        }
        NSWorkspace.shared.runningApplications.forEach { attach($0) }
    }

    /// An app that has just launched may not accept observers yet, so this retries for a few seconds.
    private func attach(_ app: NSRunningApplication, attempt: Int = 0) {
        let pid = app.processIdentifier
        guard WindowSystem.manages(app) || attempt == 0 && !app.isFinishedLaunching, observers[pid] == nil else { return }

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, name, context in
            let observer = Unmanaged<WindowObserver>.fromOpaque(context!).takeUnretainedValue()
            let moved = [kAXWindowMovedNotification, kAXWindowResizedNotification].contains(name as String)
            moved ? observer.onMove() : observer.onChange()
        }
        if WindowSystem.manages(app), AXObserverCreate(pid, callback, &observer) == .success, let observer {
            let element = AXUIElement.app(pid), context = Unmanaged.passUnretained(self).toOpaque()
            let first = AXObserverAddNotification(observer, element, kAXWindowCreatedNotification as CFString, context)
            if first == .success {
                for name in [kAXFocusedWindowChangedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
                             kAXWindowMovedNotification, kAXWindowResizedNotification] {
                    AXObserverAddNotification(observer, element, name as CFString, context)
                }
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
                observers[pid] = observer
                onChange()
                return
            }
        }
        guard attempt < 20 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            if !app.isTerminated { self?.attach(app, attempt: attempt + 1) }
        }
    }

    /// Closing is only reported per window, so each one needs its own registration.
    func watchForClose(_ windows: [Window]) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        for window in windows where !watched.contains(window.id) {
            guard let observer = observers[window.pid] else { continue }
            if AXObserverAddNotification(observer, window.element, kAXUIElementDestroyedNotification as CFString, context) == .success {
                watched.insert(window.id)
            }
        }
    }
}
