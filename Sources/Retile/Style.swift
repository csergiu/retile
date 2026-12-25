import SwiftUI
import TileCore

/// The icon's palette: cobalt wall, porcelain tiles, one marigold tile that has come loose.
enum Style {
    static let cobaltLight = Color(.displayP3, red: 0.23, green: 0.41, blue: 0.98)
    static let cobaltDark = Color(.displayP3, red: 0.07, green: 0.16, blue: 0.66)
    static let slot = Color(.displayP3, red: 0.04, green: 0.11, blue: 0.45)
    static let porcelain = Color(red: 0.965, green: 0.973, blue: 1)
    static let marigold = Color(red: 1, green: 0.718, blue: 0.149)
    static let ink = Color(red: 0.05, green: 0.09, blue: 0.27)

    /// Behind the focused window.
    static let stage = Color(.displayP3, red: 0.035, green: 0.05, blue: 0.13)

    // The panel's previews go dark with the system. The guide and icon keep their colours.
    static let deskTop = adapting(light: cobaltLight, dark: Color(.displayP3, red: 0.10, green: 0.13, blue: 0.25))
    static let deskBottom = adapting(light: cobaltDark, dark: Color(.displayP3, red: 0.05, green: 0.07, blue: 0.15))
    static let desk = LinearGradient(colors: [deskTop, deskBottom], startPoint: .top, endPoint: .bottom)
    static let deskSlot = adapting(light: slot.opacity(0.42), dark: .black.opacity(0.32))
    static let miniWindow = adapting(light: porcelain, dark: Color(.displayP3, red: 0.24, green: 0.27, blue: 0.37))

    private static func adapting(light: Color, dark: Color) -> Color {
        let light = NSColor(light), dark = NSColor(dark)
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }

    static let wall = LinearGradient(colors: [cobaltLight, cobaltDark], startPoint: .top, endPoint: .bottom)

    /// Shown while Focus is on: one window in the middle of an empty screen.
    static let focusIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.75, y: 2.75, width: 14.5, height: 12.5), xRadius: 2.5, yRadius: 2.5)
            screen.lineWidth = 1.5
            screen.stroke()
            NSBezierPath(roundedRect: NSRect(x: 6, y: 6, width: 6, height: 6), xRadius: 1.4, yRadius: 1.4).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Retile, Focus is on"
        return image
    }()

    /// The icon's shapes, as a template image for the menu bar.
    static let menuBarIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 2, y: 2, width: 6, height: 13.5), xRadius: 1.6, yRadius: 1.6).fill()
            NSBezierPath(roundedRect: NSRect(x: 9.25, y: 2, width: 6, height: 6), xRadius: 1.6, yRadius: 1.6).fill()
            let loose = NSBezierPath(roundedRect: NSRect(x: -3, y: -3, width: 6, height: 6), xRadius: 1.6, yRadius: 1.6)
            var move = AffineTransform(translationByX: 13, byY: 12.9)
            move.rotate(byDegrees: 15)
            loose.transform(using: move)
            loose.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Retile"
        return image
    }()
}

/// A shortcut drawn as keys.
struct Keys: View {
    let shortcut: Shortcut
    var onWall = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(shortcut.symbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 3)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(onWall ? Style.ink.opacity(0.12) : Color.primary.opacity(0.07), in: .rect(cornerRadius: 4.5))
            }
        }
        .foregroundStyle(onWall ? AnyShapeStyle(Style.ink) : AnyShapeStyle(.secondary))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shortcut.text.replacingOccurrences(of: "+", with: " "))
    }
}

/// A saved or current arrangement in miniature, with each app's icon on its window.
struct LayoutPicture: View {
    let displays: [SavedDisplay]
    let height: CGFloat
    var maxWidth: CGFloat = .infinity

    private static let aspect: CGFloat = {
        let size = NSScreen.main?.visibleFrame.size ?? CGSize(width: 16, height: 10)
        return size.width / size.height
    }()

    var body: some View {
        let count = CGFloat(max(displays.count, 1))
        let width = min(height * Self.aspect, (maxWidth - 4 * (count - 1)) / count)
        HStack(spacing: 4) {
            if displays.isEmpty { desktop([], width: width) }
            ForEach(Array(displays.enumerated()), id: \.offset) { desktop($1.windows, width: width) }
        }
        .accessibilityHidden(true)
    }

    private func desktop(_ windows: [SavedWindow], width: CGFloat) -> some View {
        let size = CGSize(width: width, height: width / Self.aspect)
        let corner = max(5, size.height * 0.08), margin = max(1.5, size.height * 0.02)
        return ZStack(alignment: .topLeading) {
            Style.desk
            ForEach(Array(windows.enumerated()), id: \.offset) { _, window in
                let frame = window.frame.absolute(in: CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: margin))
                    .insetBy(dx: margin / 2, dy: margin / 2)
                MiniWindow(bundleID: window.bundleID, size: frame.size, corner: corner * 0.55)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: corner, style: .continuous))
    }
}

enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundleID: String) -> NSImage? {
        if let icon = cache[bundleID] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }
}
