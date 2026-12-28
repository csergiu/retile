import SwiftUI
import TileCore

/// Something in the panel you can point at to see what it would do.
enum Pointed: Equatable {
    case retile(TilingStyle), focus, move(Placement)
}

/// The displays as they are now, in the icon's colours, with the current window in marigold.
/// Pointing at an action slides the tiles to where they would go. Clicking a window switches to it,
/// and dragging it onto another makes the two trade places.
struct Wall: View {
    let model: Model
    let pointed: Pointed?
    let width: CGFloat
    let swap: (Int, Int) -> Void
    let choose: (Int) -> Void
    @State private var hovered: Int?
    /// The window being dragged, and the one it would trade places with if you let go.
    private struct Drag { let id: Int, offset: CGSize, over: Int? }
    @State private var drag: Drag?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let padding: CGFloat = 14, tallest: CGFloat = 150

    /// Where each display is drawn.
    private var slots: [String: CGRect] {
        let sizes = model.screens.map(\.size), widths = sizes.reduce(0) { $0 + $1.width }, height = sizes.map(\.height).max() ?? 1
        let gaps = CGFloat(max(sizes.count - 1, 0)) * 8
        // One scale for every display, so they keep their relative sizes.
        let scale = min((width - 2 * padding - gaps) / max(widths, 1), tallest / max(height, 1))
        var x = (width - widths * scale - gaps) / 2
        return model.screens.reduce(into: [:]) { slots, screen in
            let size = CGSize(width: screen.size.width * scale, height: screen.size.height * scale)
            slots[screen.id] = CGRect(origin: CGPoint(x: x, y: padding + (height * scale - size.height) / 2), size: size)
            x += size.width + 8
        }
    }

    private func windows(on screen: Model.Screen) -> [SavedWindow] { model.current.first { $0.displayID == screen.id }?.windows ?? [] }

    /// The window under the pointer, other than the one being dragged.
    private func window(at point: CGPoint, in tiles: [Int: CGRect], except dragged: Int) -> Int? {
        tiles.filter { $0.key != dragged && $0.value.contains(point) }.keys.min { depth($0) < depth($1) }
    }

    private func depth(_ id: Int) -> Int { model.stacking.firstIndex(of: id) ?? 999 }

    var body: some View {
        let slots = slots
        let tiles = model.screens.reduce(into: [Int: CGRect]()) { tiles, screen in
            let slot = slots[screen.id]!.insetBy(dx: 2, dy: 2)
            for window in windows(on: screen) { tiles[window.id] = destination(of: window, on: screen).absolute(in: slot).insetBy(dx: 1, dy: 1) }
        }
        let animation: Animation? = reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.screens) { screen in
                let slot = slots[screen.id]!
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Style.deskSlot)
                    .overlay { if windows(on: screen).isEmpty { Text("No windows here").foregroundStyle(.white.opacity(0.75)) } }
                    .frame(width: slot.width, height: slot.height)
                    .offset(x: slot.minX, y: slot.minY)
            }
            ForEach(model.screens) { screen in miniWindows(on: screen, slots[screen.id]!, tiles) }
        }
        .frame(width: width, height: (slots.values.map(\.height).max() ?? 0) + 2 * padding)
        .coordinateSpace(.named("wall"))
        .background(Style.desk)
        .background(alignment: .top) { Style.deskTop.frame(height: 40).offset(y: -30) } // colours the popover's arrow
        .animation(animation, value: pointed)
        .animation(animation, value: model.current)
        .animation(animation, value: drag?.over)
        .animation(animation, value: drag?.id)
    }

    private func miniWindows(on screen: Model.Screen, _ slot: CGRect, _ tiles: [Int: CGRect]) -> some View {
        let size = slot.size, windows = windows(on: screen), hasDragged = windows.contains { $0.id == drag?.id }
        let isActive = windows.contains { $0.id == model.currentWindow }
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(windows, id: \.id) { window in
                let isCurrent = window.id == model.currentWindow, isDragged = window.id == drag?.id
                // The window you're about to drop on moves out of the way, into the place it would get.
                let tile = drag.flatMap { $0.over == window.id ? tiles[$0.id] : nil } ?? tiles[window.id]!
                let frame = tile.offsetBy(dx: -slot.minX + (isDragged ? drag!.offset.width : 0), dy: -slot.minY + (isDragged ? drag!.offset.height : 0))
                Button { choose(window.id) } label: {
                    MiniWindow(bundleID: window.bundleID, size: frame.size, corner: 6, isCurrent: isCurrent)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Style.marigold, lineWidth: hovered == window.id && !isCurrent ? 2.5 : 0)
                        }
                }
                    .buttonStyle(.plain)
                    .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("wall")).onChanged { value in
                        drag = Drag(id: window.id, offset: value.translation, over: self.window(at: value.location, in: tiles, except: window.id))
                    }.onEnded { value in
                        if let other = self.window(at: value.location, in: tiles, except: window.id) { swap(window.id, other) }
                        drag = nil
                    })
                    .onHover { inside in
                        if inside { hovered = window.id } else if hovered == window.id { hovered = nil }
                    }
                    .help(window.title.isEmpty ? window.appName : window.title)
                    .accessibilityLabel("Switch to \(window.appName), \(window.title)")
                    .offset(x: frame.minX, y: frame.minY)
                    .opacity(pointed == .focus && !model.focusing && isActive && !isCurrent ? 0 : 1)
                    .transaction { if isDragged { $0.animation = nil } } // it follows the pointer exactly
                    // The same stacking as on screen, so you click what you see.
                    .zIndex(isDragged ? 1002 : isCurrent && pointed != nil ? 1001 : 1000 - Double(depth(window.id)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous).inset(by: drag == nil ? 0 : -width)) // a dragged window can leave its display
        .offset(x: slot.minX, y: slot.minY)
        .zIndex(hasDragged ? 1 : 0)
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
