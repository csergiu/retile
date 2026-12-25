import SwiftUI

/// A sheet of colour right behind one window, over everything else.
/// Focus uses a solid one as its stage, and dimming uses a faint one. Plain colour rather than a blur,
/// because macOS draws blurs as flat gray when Reduce Transparency is on.
final class Backdrop {
    private var panes: [NSWindow] = []
    private let color: NSColor
    /// Changes at once if it is showing.
    var opacity: CGFloat { didSet { if opacity != oldValue { NSWindow.fade(panes, to: opacity, 0) } } }
    private let spaces: NSWindow.CollectionBehavior

    init(color: NSColor, opacity: CGFloat = 1, spaces: NSWindow.CollectionBehavior = []) {
        self.color = color
        self.opacity = opacity
        self.spaces = spaces
    }

    func show(behind id: CGWindowID, duration: TimeInterval) {
        guard panes.isEmpty else { return keep(behind: id) }
        panes = NSWindow.sheets(of: color, spaces: spaces)
        panes.forEach { $0.order(.below, relativeTo: Int(id)) }
        NSWindow.fade(panes, to: opacity, duration)
    }

    /// Puts it back right behind the window, over anything that has turned up since.
    func keep(behind id: CGWindowID) { panes.forEach { $0.order(.below, relativeTo: Int(id)) } }

    func hide(duration: TimeInterval) {
        guard !panes.isEmpty else { return }
        let leaving = panes
        panes = []
        NSWindow.fade(leaving, to: 0, duration) { leaving.forEach { $0.close() } }
    }

    /// Fits it to the displays after they change.
    func rebuild(behind id: CGWindowID) {
        guard !panes.isEmpty else { return }
        panes.forEach { $0.close() }
        panes = []
        show(behind: id, duration: 0)
    }
}

/// Covers every display while windows change places, then clears.
/// Only its opacity changes, which the graphics hardware does on its own, so a busy app can't make it stutter.
final class Curtain {
    private let color: NSColor
    private var panes: [NSWindow] = []
    private var isDown = false, isLowering = false
    private var waiting: [() -> Void] = []
    /// Tells a fade that finished from one that was overtaken.
    private var turn = 0

    init(color: NSColor) { self.color = color }

    /// Runs `then` once nothing behind the curtain can be seen.
    func lower(over duration: TimeInterval, then: @escaping () -> Void) {
        if isDown { return then() }
        waiting.append(then)
        if isLowering { return }
        isLowering = true
        turn += 1
        if panes.isEmpty {
            panes = NSWindow.sheets(of: color)
            panes.forEach { $0.level = .floating; $0.orderFrontRegardless() }
        }
        let done = { [weak self, turn] in
            guard let self, self.turn == turn else { return }
            self.isLowering = false
            self.isDown = true
            let actions = self.waiting
            self.waiting = []
            actions.forEach { $0() }
        }
        NSWindow.fade(panes, to: 1, duration) {
            // Give it a few frames to really be on screen before anything changes behind it.
            CATransaction.flush()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: done)
        }
    }

    func raise(over duration: TimeInterval) {
        guard isDown else { return }
        isDown = false
        turn += 1
        NSWindow.fade(panes, to: 0, duration) { [weak self, turn] in
            guard let self, self.turn == turn else { return }
            self.panes.forEach { $0.close() }
            self.panes = []
        }
    }
}

private extension NSWindow {
    /// One clear, click-through window per display.
    static func sheets(of color: NSColor, spaces: CollectionBehavior = []) -> [NSWindow] {
        NSScreen.screens.map { screen in
            let sheet = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            sheet.backgroundColor = color
            sheet.isReleasedWhenClosed = false
            sheet.ignoresMouseEvents = true
            sheet.animationBehavior = .none
            sheet.hasShadow = false
            sheet.collectionBehavior = spaces.union([.transient, .ignoresCycle])
            sheet.alphaValue = 0
            sheet.setFrame(screen.frame, display: false)
            return sheet
        }
    }

    static func fade(_ windows: [NSWindow], to alpha: CGFloat, _ duration: TimeInterval, then: @escaping () -> Void = {}) {
        guard duration > 0 else {
            windows.forEach { $0.alphaValue = alpha }
            return then()
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            windows.forEach { $0.animator().alphaValue = alpha }
        }, completionHandler: then)
    }
}
