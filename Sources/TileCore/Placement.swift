import CoreGraphics

/// Places to send the current window, matching Rectangle's menu, order and behaviour.
public enum Placement: String, CaseIterable, Sendable {
    case leftHalf, rightHalf, centerHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird, firstTwoThirds, lastTwoThirds
    case maximize, almostMaximize, maximizeHeight, smaller, larger, center, restore

    /// "firstTwoThirds" → "First Two Thirds"
    public var title: String {
        rawValue.reduce(into: "") { $0 += $1.isUppercase ? " \($1)" : $0.isEmpty ? $1.uppercased() : String($1) }
    }

    var defaultShortcut: String? {
        switch self {
        case .leftHalf: "alt+cmd+left"
        case .rightHalf: "alt+cmd+right"
        case .topHalf: "alt+cmd+up"
        case .bottomHalf: "alt+cmd+down"
        case .topLeft: "ctrl+alt+u"
        case .topRight: "ctrl+alt+i"
        case .bottomLeft: "ctrl+alt+j"
        case .bottomRight: "ctrl+alt+k"
        case .firstThird: "ctrl+alt+d"
        case .centerThird: "ctrl+alt+f"
        case .lastThird: "ctrl+alt+g"
        case .firstTwoThirds: "ctrl+alt+e"
        case .lastTwoThirds: "ctrl+alt+t"
        case .maximize: "alt+cmd+return"
        case .maximizeHeight: "ctrl+alt+shift+up"
        case .smaller: "ctrl+alt+-"
        case .larger: "ctrl+alt+="
        case .center: "ctrl+alt+c"
        case .restore: "ctrl+alt+delete"
        case .centerHalf, .almostMaximize: nil
        }
    }

    /// The part of the display this fills, or nil if it depends on the window.
    /// Thirds and the center half run across the longer side, so they stack on a portrait display.
    public func share(wide: Bool) -> CGRect? {
        func slice(_ start: CGFloat, _ length: CGFloat) -> CGRect {
            wide ? CGRect(x: start, y: 0, width: length, height: 1) : CGRect(x: 0, y: start, width: 1, height: length)
        }
        let third: CGFloat = 1 / 3
        return switch self {
        case .leftHalf: CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .centerHalf: slice(0.25, 0.5)
        case .topHalf: CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .firstThird: slice(0, third)
        case .centerThird: slice(third, third)
        case .lastThird: slice(2 * third, third)
        case .firstTwoThirds: slice(0, 2 * third)
        case .lastTwoThirds: slice(third, 2 * third)
        case .maximize: CGRect(x: 0, y: 0, width: 1, height: 1)
        case .almostMaximize, .maximizeHeight, .smaller, .larger, .center, .restore: nil
        }
    }

    /// Where the window goes. Nil for restore, which needs the window's history.
    public func frame(for window: CGRect, in usable: CGRect, gap: CGFloat) -> CGRect? {
        if let share = share(wide: usable.width >= usable.height) {
            // The same gaps as tiles, so a half lines up with a tiled half.
            return share.absolute(in: usable.insetBy(dx: gap / 2, dy: gap / 2)).insetBy(dx: gap / 2, dy: gap / 2)
        }
        switch self {
        case .almostMaximize:
            return CGRect(x: 0, y: 0, width: (usable.width * 0.9).rounded(), height: (usable.height * 0.9).rounded()).centred(in: usable)
        case .maximizeHeight:
            return CGRect(x: window.minX, y: usable.minY + gap, width: window.width, height: usable.height - 2 * gap)
        case .smaller, .larger:
            let step: CGFloat = self == .larger ? 30 : -30
            // Never under a quarter of the display, unless it already was.
            func size(_ now: CGFloat, _ most: CGFloat) -> CGFloat { min(max(now + step, min(now, most / 4)), most) }
            let sized = CGRect(x: 0, y: 0, width: size(window.width, usable.width), height: size(window.height, usable.height))
            return sized.centred(in: window).kept(in: usable)
        case .center:
            return CGRect(x: 0, y: 0, width: min(window.width, usable.width), height: min(window.height, usable.height)).centred(in: usable)
        default:
            return nil
        }
    }
}

extension CGRect {
    /// Slid, not resized, to sit inside `container`.
    func kept(in container: CGRect) -> CGRect {
        CGRect(x: max(container.minX, min(minX, container.maxX - width)), y: max(container.minY, min(minY, container.maxY - height)),
               width: width, height: height)
    }
}
