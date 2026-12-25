import AppKit

/// A blur that comes up behind one window, so everything else can go away unseen.
final class Backdrop {
    private var panes: [NSWindow] = []

    func show(behind id: CGWindowID, duration: TimeInterval) {
        remove()
        panes = NSScreen.screens.map { screen in
            let pane = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            let blur = NSVisualEffectView()
            blur.material = .fullScreenUI
            blur.state = .active
            pane.contentView = blur
            pane.isOpaque = false
            pane.backgroundColor = .clear
            pane.isReleasedWhenClosed = false
            pane.ignoresMouseEvents = true
            pane.animationBehavior = .none
            pane.collectionBehavior = [.transient, .ignoresCycle]
            pane.alphaValue = 0
            pane.setFrame(screen.frame, display: false)
            pane.order(.below, relativeTo: Int(id))
            return pane
        }
        fade(to: 1, duration)
    }

    /// Puts it back right behind the window, over anything that has turned up since.
    func keep(behind id: CGWindowID) { panes.forEach { $0.order(.below, relativeTo: Int(id)) } }

    func hide(duration: TimeInterval) {
        guard !panes.isEmpty else { return }
        let leaving = panes
        panes = []
        fade(leaving, to: 0, duration) { leaving.forEach { $0.close() } }
    }

    func remove() {
        panes.forEach { $0.close() }
        panes = []
    }

    private func fade(_ windows: [NSWindow]? = nil, to alpha: CGFloat, _ duration: TimeInterval, then: @escaping () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            (windows ?? panes).forEach { $0.animator().alphaValue = alpha }
        }, completionHandler: then)
    }
}
