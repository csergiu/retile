import AppKit
import ScreenCaptureKit

/// Takes a window's place on screen while the real one changes size unseen.
///
/// macOS moves and resizes another app's window in separate steps, and the app redraws after each, so animating the
/// real window always tears. This is a picture of it instead, moved by the graphics hardware. Without Screen Recording
/// access it is a blank window with the app's icon.
final class StandIn {
    private static let duration = 0.46

    private var panel: NSWindow?
    private let body = CALayer(), clip = CALayer(), icon = CALayer()
    private var content: CALayer?
    private var window: Window?
    private var target = CGRect.zero
    private var movedAt = 0.0
    private var hasPicture = false, isRefreshing = false
    /// Changes with each use, so late pictures and timers from the last one are ignored.
    private var turn = 0

    static var canShowWindows: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["RETILE_NO_PICTURES"] != nil { return false }
        #endif
        return CGPreflightScreenCaptureAccess()
    }

    /// Gets the capture service going, which makes the first real picture much quicker.
    static func warmUp() {
        if canShowWindows { Task { _ = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) } }
    }

    /// Covers the window exactly, then calls `ready` and sets off for `target`.
    func begin(_ window: Window, from start: CGRect, to target: CGRect, on display: Display, ready: @escaping () -> Void) {
        turn += 1
        let turn = turn
        // Already out there, so turn round from wherever it has got to.
        if panel != nil, self.window?.id == window.id {
            ready()
            return move(to: target)
        }
        remove()
        self.turn = turn
        self.window = window
        picture(of: window.id, wait: 0.35) { [weak self] image in
            guard let self, self.turn == turn else { return }
            self.build(start, on: display, image)
            // The icon has to finish fading in over the window before the window can go.
            DispatchQueue.main.asyncAfter(deadline: .now() + (image == nil ? 0.13 : 0)) { [weak self] in
                guard let self, self.turn == turn else { return }
                ready()
                self.move(to: target)
            }
        }
    }

    /// Changes course, if the window turned out not to fit where it was going.
    func aim(at frame: CGRect) { if panel != nil, frame != target { move(to: frame) } }

    /// Fades to a picture of the window as it looks now that it has been resized.
    func refresh() {
        guard hasPicture, let window else { return }
        isRefreshing = true
        let turn = turn
        picture(of: window.id, wait: 0.4) { [weak self] image in
            guard let self, self.turn == turn else { return }
            self.isRefreshing = false
            if let image { self.show(image, fade: 0.2) }
        }
    }

    /// Calls `reveal` when the stand-in and the real window match, then hands over to the real one.
    func land(_ reveal: @escaping () -> Void) {
        guard panel != nil else { return reveal() }
        let turn = turn
        let left = Self.duration - (CACurrentMediaTime() - movedAt)
        guard left <= 0, !isRefreshing else {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(left, 0.02)) { [weak self] in
                // Overtaken by another trip, which will land instead.
                if self?.turn == turn { self?.land(reveal) }
            }
            return
        }
        reveal()
        // A picture is identical to the window, so it can just go. The icon has to fade.
        let fade = hasPicture ? 0.0 : 0.22
        if fade > 0 { animate(body, "opacity", from: 1, to: 0, fade) }
        DispatchQueue.main.asyncAfter(deadline: .now() + fade + 0.06) { [weak self] in
            if self?.turn == turn { self?.remove() }
        }
    }

    func remove() {
        turn += 1
        panel?.close()
        panel = nil
        content = nil
        window = nil
        isRefreshing = false
        [body, clip, icon].forEach { $0.removeAllAnimations(); $0.sublayers?.forEach { $0.removeFromSuperlayer() } }
    }

    // MARK: Layers

    private func build(_ start: CGRect, on display: Display, _ image: CGImage?) {
        let full = display.full, top = NSScreen.screens.first?.frame.maxY ?? 0
        let panel = NSWindow(contentRect: CGRect(x: full.minX, y: top - full.maxY, width: full.width, height: full.height),
                             styleMask: .borderless, backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1) // in front of the curtain
        panel.collectionBehavior = [.transient, .ignoresCycle]
        let view = TopLeftView()
        view.wantsLayer = true
        panel.contentView = view
        origin = full.origin

        quietly {
            hasPicture = image != nil
            body.opacity = 1
            body.shadowColor = .black
            body.shadowOpacity = 0.35
            body.shadowRadius = 22
            body.shadowOffset = CGSize(width: 0, height: 14)
            clip.masksToBounds = true
            clip.cornerCurve = .continuous
            clip.cornerRadius = 16
            clip.backgroundColor = nil
            view.layer!.addSublayer(body)
            body.addSublayer(clip)
            place(local(start))
        }
        if let image {
            show(image, fade: 0)
        } else {
            quietly {
                clip.backgroundColor = NSColor.windowBackgroundColor.cgColor
                icon.contents = window.flatMap { AppIcons.icon(for: $0.bundleID) }?.layerContents(forContentsScale: panel.backingScaleFactor * 2)
                icon.bounds = CGRect(x: 0, y: 0, width: 128, height: 128)
                clip.addSublayer(icon)
            }
            animate(body, "opacity", from: 0, to: 1, 0.12)
        }
        self.panel = panel
        panel.orderFrontRegardless()
        CATransaction.flush() // on screen before anything behind it changes
    }

    private var origin = CGPoint.zero
    private func local(_ frame: CGRect) -> CGRect { frame.offsetBy(dx: -origin.x, dy: -origin.y) }

    /// The content keeps its own size and stays in the top left corner, so text never stretches.
    private func show(_ image: CGImage, fade: TimeInterval) {
        let scale = panel?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let old = content, layer = CALayer()
        quietly {
            layer.contents = image
            layer.anchorPoint = .zero
            layer.bounds = CGRect(x: 0, y: 0, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            layer.position = .zero
            layer.contentsScale = scale
            clip.addSublayer(layer)
            // Where the window is now bigger than its picture, carry on its own colour.
            clip.backgroundColor = image.colourNearBottom ?? NSColor.windowBackgroundColor.cgColor
        }
        content = layer
        guard fade > 0 else { return }
        animate(layer, "opacity", from: 0, to: 1, fade)
        DispatchQueue.main.asyncAfter(deadline: .now() + fade + 0.05) { old?.removeFromSuperlayer() }
    }

    private func place(_ frame: CGRect) {
        body.bounds = CGRect(origin: .zero, size: frame.size)
        body.position = CGPoint(x: frame.midX, y: frame.midY)
        body.shadowPath = CGPath(roundedRect: body.bounds, cornerWidth: 16, cornerHeight: 16, transform: nil)
        clip.bounds = body.bounds
        clip.position = CGPoint(x: frame.width / 2, y: frame.height / 2)
        icon.position = clip.position
    }

    private func move(to frame: CGRect) {
        target = frame
        movedAt = CACurrentMediaTime()
        let layers = [body, clip, icon]
        let from = layers.map { ($0.presentation() ?? $0).position }, sizes = layers.map { ($0.presentation() ?? $0).bounds }
        let shadow = (body.presentation() ?? body).shadowPath
        quietly { place(local(frame)) }
        for (i, layer) in layers.enumerated() {
            spring(layer, "position", from: from[i], to: layer.position)
            if layer !== icon { spring(layer, "bounds", from: sizes[i], to: layer.bounds) }
        }
        spring(body, "shadowPath", from: shadow as Any, to: body.shadowPath as Any)
    }

    /// Quick to leave, soft to arrive, no bounce.
    private func spring(_ layer: CALayer, _ key: String, from: Any, to: Any) {
        let spring = CASpringAnimation(perceptualDuration: 0.36, bounce: 0)
        spring.keyPath = key
        spring.fromValue = from
        spring.toValue = to
        spring.duration = Self.duration
        layer.add(spring, forKey: key)
    }

    private func animate(_ layer: CALayer, _ key: String, from: Any, to: Any, _ duration: TimeInterval) {
        let change = CABasicAnimation(keyPath: key)
        change.fromValue = from
        change.toValue = to
        change.duration = duration
        change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        change.fillMode = .forwards
        change.isRemovedOnCompletion = false
        layer.add(change, forKey: key)
    }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    // MARK: Pictures

    /// Calls back once on the main thread, with nil if there is no access or it takes longer than `wait`.
    private func picture(of id: CGWindowID, wait: TimeInterval, then: @escaping (CGImage?) -> Void) {
        guard Self.canShowWindows else { return then(nil) }
        var isDone = false
        let finish: (CGImage?) -> Void = { image in
            if !isDone { isDone = true; then(image) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { finish(nil) }
        Task {
            let image = await Self.capture(id)
            await MainActor.run { finish(image) }
        }
    }

    private static func capture(_ id: CGWindowID) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let window = content.windows.first(where: { $0.windowID == id }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window), settings = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        settings.width = Int(window.frame.width * scale)
        settings.height = Int(window.frame.height * scale)
        settings.showsCursor = false
        settings.shouldBeOpaque = false
        settings.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
    }
}

/// Counts from the top left, like window positions.
private final class TopLeftView: NSView {
    override var isFlipped: Bool { true }
}

private extension CGImage {
    /// The colour just inside the bottom edge.
    var colourNearBottom: CGColor? {
        guard let strip = cropping(to: CGRect(x: width / 2, y: max(height - 6, 0), width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return CGColor(colorSpace: space, components: pixel.map { CGFloat($0) / 255 })
    }
}
