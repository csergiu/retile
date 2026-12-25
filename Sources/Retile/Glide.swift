import AppKit
import TileCore

/// Moves another app's window smoothly. Every step waits for that app to answer, so this runs on its own thread,
/// where a slow app can hold up neither the blur nor Retile.
final class Glide {
    private let lock = NSLock()
    private var cancelled = false

    /// Apps whose windows took too long to redraw last time.
    private static var slowApps: Set<pid_t> = []

    /// `then` runs on the main thread, with false if the glide was cancelled.
    init(_ window: Window, from start: CGRect, to end: CGRect, duration: TimeInterval, framesPerSecond: Int, then: @escaping (_ arrived: Bool) -> Void) {
        let slow = Self.slowApps.contains(window.pid)
        let thread = Thread { [self] in
            let tooSlow = run(window.element, start, end, duration, 1 / Double(max(framesPerSecond, 60)), resizeOnce: slow)
            DispatchQueue.main.async { [self] in
                if tooSlow { Self.slowApps.insert(window.pid) }
                then(!cancelled)
            }
        }
        thread.name = "Retile glide"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Stops the glide. Once this returns, it won't touch the window again.
    func cancel() { lock.withLock { cancelled = true } }

    /// Returns true if the app couldn't keep up with being resized.
    private func run(_ element: AXUIElement, _ start: CGRect, _ end: CGRect, _ duration: TimeInterval, _ frame: TimeInterval, resizeOnce: Bool) -> Bool {
        let began = CACurrentMediaTime()
        var jump = resizeOnce, tooSlow = false, last = start, slowSteps = 0, sized = false

        while true {
            let now = CACurrentMediaTime(), time = min((now - began) / duration, 1)
            var step = start.moved(towards: end, by: Self.settle(time))
            // Moving is cheap for any app, resizing isn't. So a slow app takes its new size at once and only the move is animated.
            if jump { step = end.offsetBy(dx: (step.midX - end.midX).rounded(), dy: (step.midY - end.midY).rounded()) }

            let stopped = lock.withLock {
                guard !cancelled else { return true }
                if step.origin != last.origin { element.setOrigin(step.origin) }
                if step.size != last.size, !jump || !sized { element.setSize(step.size); sized = jump }
                return false
            }
            if stopped || time >= 1 { return tooSlow }
            last = step

            let spent = CACurrentMediaTime() - now
            slowSteps += spent > 0.028 ? 1 : 0
            if slowSteps == 2 && !jump { jump = true; tooSlow = true }
            if spent < frame { Thread.sleep(forTimeInterval: frame - spent) }
        }
    }

    /// Sets off quickly and stops without overshooting, from 0 to 1.
    static func settle(_ time: Double) -> Double {
        let pull = 9.0
        func rise(_ t: Double) -> Double { 1 - (1 + pull * t) * exp(-pull * t) }
        return rise(time) / rise(1)
    }
}
