import SwiftUI
import TileCore

/// Something in the panel you can point at to see what it would do.
enum Pointed: Equatable {
    case retile(TilingStyle), focus, move(Placement)
}

/// The displays as they are now, in the icon's colours, with the current window in marigold.
/// Pointing at an action slides the tiles to where they would go. Clicking a window switches to it.
struct Wall: View {
    let model: Model
    let pointed: Pointed?
    let width: CGFloat
    let choose: (Int) -> Void
    @State private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let padding: CGFloat = 14, tallest: CGFloat = 150

    var body: some View {
        let sizes = model.screens.map(\.size)
        let gaps = CGFloat(max(sizes.count - 1, 0)) * 8
        // One scale for every display, so they keep their relative sizes.
        let scale = min((width - 2 * padding - gaps) / max(sizes.reduce(0) { $0 + $1.width }, 1), tallest / max(sizes.map(\.height).max() ?? 1, 1))
        HStack(alignment: .center, spacing: 8) {
            ForEach(model.screens) { screen in display(screen, scale) }
        }
        .padding(padding)
        .frame(width: width)
        .background(Style.desk)
        .background(alignment: .top) { Style.deskTop.frame(height: 40).offset(y: -30) } // colours the popover's arrow
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: pointed)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: model.current)
    }

    private func display(_ screen: Model.Screen, _ scale: CGFloat) -> some View {
        let size = CGSize(width: screen.size.width * scale, height: screen.size.height * scale)
        let windows = model.current.first { $0.displayID == screen.id }?.windows ?? []
        let isActive = windows.contains { $0.id == model.currentWindow }
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Style.deskSlot)
            if windows.isEmpty {
                Text("No windows here").foregroundStyle(.white.opacity(0.75)).frame(width: size.width, height: size.height)
            }
            ForEach(windows, id: \.id) { window in
                let isCurrent = window.id == model.currentWindow
                let frame = destination(of: window, on: screen).absolute(in: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)).insetBy(dx: 1, dy: 1)
                Button { choose(window.id) } label: {
                    MiniWindow(bundleID: window.bundleID, size: frame.size, corner: 6, isCurrent: isCurrent)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Style.marigold, lineWidth: hovered == window.id && !isCurrent ? 2.5 : 0)
                        }
                }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hovered = window.id } else if hovered == window.id { hovered = nil }
                    }
                    .help(window.title.isEmpty ? window.appName : window.title)
                    .accessibilityLabel("Switch to \(window.appName), \(window.title)")
                    .offset(x: frame.minX, y: frame.minY)
                    .opacity(pointed == .focus && !model.focusing && isActive && !isCurrent ? 0 : 1)
                    // The same stacking as on screen, so you click what you see.
                    .zIndex(isCurrent && pointed != nil ? 1001 : 1000 - Double(model.stacking.firstIndex(of: window.id) ?? 999))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: 9, style: .continuous))
    }

    private func destination(of window: SavedWindow, on screen: Model.Screen) -> CGRect {
        let usable = CGRect(origin: .zero, size: screen.size), isCurrent = window.id == model.currentWindow
        switch pointed {
        case .retile(let style):
            return screen.isActive ? model.retiled[style]?[window.id] ?? window.frame : window.frame
        case .focus where isCurrent && !model.focusing:
            return model.config.focusFrame(in: usable).relative(to: usable)
        case .move(.restore) where isCurrent:
            return model.restored ?? window.frame
        case .move(let placement) where isCurrent:
            let now = window.frame.absolute(in: usable)
            return placement.frame(for: now, in: usable, gap: model.config.gap)?.relative(to: usable) ?? window.frame
        default:
            return window.frame
        }
    }
}

/// A window in miniature, with its app's icon.
struct MiniWindow: View {
    let bundleID: String
    let size: CGSize
    let corner: CGFloat
    var isCurrent = false

    var body: some View {
        let icon = min(min(size.width, size.height) * 0.52, 36)
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(isCurrent ? Style.marigold : Style.miniWindow)
            .shadow(color: .black.opacity(isCurrent ? 0.35 : 0.25), radius: isCurrent ? 3 : 1, y: isCurrent ? 1.5 : 0.5)
            .overlay {
                if let image = AppIcons.icon(for: bundleID) { Image(nsImage: image).resizable().frame(width: icon, height: icon) }
            }
            .frame(width: max(size.width, 3), height: max(size.height, 3))
    }
}
