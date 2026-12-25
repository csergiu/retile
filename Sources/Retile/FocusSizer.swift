import SwiftUI
import TileCore

/// A display's real proportions, with the part left free by the menu bar and Dock.
struct ScreenShape: Equatable {
    var size = CGSize(width: 1512, height: 982)
    /// From the top left.
    var usable = CGRect(x: 0, y: 33, width: 1512, height: 949)

    init() {}

    init(_ screen: NSScreen) {
        let full = screen.frame, free = screen.visibleFrame
        size = full.size
        usable = CGRect(x: free.minX - full.minX, y: full.maxY - free.maxY, width: free.width, height: free.height)
    }

    func scale(fitting space: CGSize) -> CGFloat { min(space.width / size.width, space.height / size.height) }
}

/// The display in miniature, with the focused window where Focus would put it.
struct ScreenPicture: View {
    let screen: ScreenShape
    let config: Config
    let fitting: CGSize
    /// Widens the gap when it would be too thin to see.
    var smallestGap: CGFloat = 0

    var body: some View {
        let scale = screen.scale(fitting: fitting), frame = Self.frame(config, screen, scale, smallestGap)
        ZStack(alignment: .topLeading) {
            Style.stage
            Rectangle().fill(.white.opacity(0.2)).frame(height: screen.usable.minY * scale) // the menu bar
            DummyWindow(hasDots: frame.height > 48) // or they would run into the chevrons
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
        }
        .frame(width: screen.size.width * scale, height: screen.size.height * scale)
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
    }

    static func frame(_ config: Config, _ screen: ScreenShape, _ scale: CGFloat, _ smallestGap: CGFloat = 0) -> CGRect {
        var config = config
        config.gap = max(config.gap, smallestGap / scale)
        let real = config.focusFrame(in: screen.usable)
        return CGRect(x: real.minX * scale, y: real.minY * scale, width: real.width * scale, height: real.height * scale)
    }
}

private struct DummyWindow: View {
    let hasDots: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Style.marigold)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(Style.ink.opacity(0.28)).frame(width: 4, height: 4) }
                }
                .padding(6)
                .opacity(hasDots ? 1 : 0)
            }
    }
}

/// Sets the size of the centered window by dragging its edges on a model of the display.
struct FocusSizer: View {
    let config: Config
    let screen: ScreenShape
    /// Called with every step of a drag, or nil if it came to nothing. `commit` is called when it ends.
    let change: (Config?) -> Void
    let commit: (Config) -> Void

    /// The config when the drag began, which every step is measured from.
    @State private var start: Config?
    private let fitting = CGSize(width: 392, height: 230)

    var body: some View {
        let scale = screen.scale(fitting: fitting), frame = ScreenPicture.frame(config, screen, scale)
        let shares = config.focusShares(in: screen.usable)
        VStack(spacing: 14) {
            ScreenPicture(screen: screen, config: config, fitting: fitting)
                .overlay(alignment: .topLeading) {
                    ForEach(Edge.allCases, id: \.self) { edge in
                        let isSide = edge == .leading || edge == .trailing
                        EdgeHandle(edge: edge, share: isSide ? shares.width : shares.height) { by in
                            step(edge, by, shares)
                        }
                        .frame(width: isSide ? 24 : max(frame.width - 24, 24), height: isSide ? max(frame.height - 24, 24) : 24)
                        .contentShape(.rect)
                        .gesture(drag(edge, scale))
                        .position(x: edge == .leading ? frame.minX : edge == .trailing ? frame.maxX : frame.midX,
                                  y: edge == .top ? frame.minY : edge == .bottom ? frame.maxY : frame.midY)
                    }
                }
            HStack(spacing: 22) {
                measure("Width", shares.width)
                measure("Height", shares.height)
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                if config.hasAutomaticFocusSize {
                    Text("Automatic").foregroundStyle(.secondary)
                } else {
                    Button("Reset") {
                        var new = config
                        new.focusWidth = nil
                        new.focusHeight = nil
                        commit(new)
                    }
                    .buttonStyle(.link)
                    .help("Go back to a size that suits each display")
                }
            }
            .frame(width: max(screen.size.width * scale, 330))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func measure(_ name: String, _ share: CGFloat) -> some View {
        HStack(spacing: 6) {
            Text(name).foregroundStyle(.secondary)
            Text("\(Int((share * 100).rounded()))%").fontWeight(.semibold).monospacedDigit().frame(width: 42, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// The window is centered, so each edge moves the opposite one as far the other way.
    private func drag(_ edge: Edge, _ scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                let from = start ?? config
                start = from
                change(resized(edge, from, value.translation, scale))
            }
            .onEnded { value in
                let from = start ?? config
                start = nil
                if value.translation == .zero { return change(nil) }
                commit(resized(edge, from, value.translation, scale))
            }
    }

    private func resized(_ edge: Edge, _ from: Config, _ moved: CGSize, _ scale: CGFloat) -> Config {
        let area = screen.usable.insetBy(dx: from.gap, dy: from.gap), size = from.focusShares(in: screen.usable)
        var new = from
        switch edge {
        case .leading, .trailing:
            let out = edge == .trailing ? moved.width : -moved.width
            new.resizeFocus(width: size.width + 2 * out / (area.width * scale))
        case .top, .bottom:
            let out = edge == .bottom ? moved.height : -moved.height
            new.resizeFocus(height: size.height + 2 * out / (area.height * scale))
        }
        return new
    }

    private func step(_ edge: Edge, _ by: CGFloat, _ shares: CGSize) {
        var new = config
        if edge == .leading || edge == .trailing {
            new.resizeFocus(width: shares.width + by)
        } else {
            new.resizeFocus(height: shares.height + by)
        }
        commit(new)
    }
}

/// A chevron in the middle of an edge, just inside the window. The whole edge can be dragged.
private struct EdgeHandle: View {
    let edge: Edge
    let share: CGFloat
    let step: (CGFloat) -> Void
    @State private var hovering = false

    private var isSide: Bool { edge == .leading || edge == .trailing }
    private var name: String {
        switch edge {
        case .top: "Top edge"
        case .bottom: "Bottom edge"
        case .leading: "Left edge"
        case .trailing: "Right edge"
        }
    }

    private var chevron: String {
        switch edge {
        case .top: "chevron.compact.up"
        case .bottom: "chevron.compact.down"
        case .leading: "chevron.compact.left"
        case .trailing: "chevron.compact.right"
        }
    }
    private var inside: CGSize {
        switch edge {
        case .top: CGSize(width: 0, height: 8)
        case .bottom: CGSize(width: 0, height: -8)
        case .leading: CGSize(width: 8, height: 0)
        case .trailing: CGSize(width: -8, height: 0)
        }
    }

    var body: some View {
        Color.clear
            .overlay {
                Image(systemName: chevron)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Style.ink.opacity(hovering ? 1 : 0.5))
                    .offset(inside)
                    .animation(.easeOut(duration: 0.12), value: hovering)
            }
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    hovering = true
                    (isSide ? NSCursor.resizeLeftRight : .resizeUpDown).set()
                case .ended:
                    hovering = false
                    NSCursor.arrow.set()
                }
            }
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue("\(isSide ? "Width" : "Height") \(Int((share * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in step(direction == .increment ? 0.05 : -0.05) }
    }
}
