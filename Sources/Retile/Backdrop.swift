import SwiftUI

/// A sheet of colour right behind one window, over everything else.
/// Focus uses a solid one as its stage, and dimming uses a faint one. Plain colour rather than a blur,
/// because macOS draws blurs as flat gray when Reduce Transparency is on.
final class Backdrop {
    private var panes: [NSWindow] = []
    private let color: NSColor
    private let opacity: CGFloat
    private let spaces: NSWindow.CollectionBehavior

    init(color: NSColor, opacity: CGFloat = 1, spaces: NSWindow.CollectionBehavior = []) {
        self.color = color
        self.opacity = opacity
        self.spaces = spaces
    }

    func show(behind id: CGWindowID, duration: TimeInterval) {
        guard panes.isEmpty else { return keep(behind: id) }
        panes = NSScreen.screens.map { screen in
            let pane = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            pane.backgroundColor = color
            pane.isReleasedWhenClosed = false
            pane.ignoresMouseEvents = true
            pane.animationBehavior = .none
            pane.hasShadow = false
            pane.collectionBehavior = spaces.union([.transient, .ignoresCycle])
            pane.alphaValue = 0
            pane.setFrame(screen.frame, display: false)
            pane.order(.below, relativeTo: Int(id))
            return pane
        }
        fade(panes, to: opacity, duration)
    }

    /// Puts it back right behind the window, over anything that has turned up since.
    func keep(behind id: CGWindowID) { panes.forEach { $0.order(.below, relativeTo: Int(id)) } }

    func hide(duration: TimeInterval) {
        guard !panes.isEmpty else { return }
        let leaving = panes
        panes = []
        fade(leaving, to: 0, duration) { leaving.forEach { $0.close() } }
    }

    /// Fits it to the displays after they change.
    func rebuild(behind id: CGWindowID) {
        guard !panes.isEmpty else { return }
        panes.forEach { $0.close() }
        panes = []
        show(behind: id, duration: 0)
    }

    private func fade(_ windows: [NSWindow], to alpha: CGFloat, _ duration: TimeInterval, then: @escaping () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            windows.forEach { $0.animator().alphaValue = alpha }
        }, completionHandler: then)
    }
}
