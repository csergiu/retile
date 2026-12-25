import SwiftUI
import TileCore

/// The guide's desktop. It uses the real layout code, so it tiles exactly as the app does.
@Observable
final class DemoDesktop {
    struct Pane: Identifiable {
        let id: Int
        var frame: CGRect
        var tilt = 0.0
        var hidden = false
    }

    enum Arrangement: String, CaseIterable { case writing = "Writing", coding = "Coding" }

    static let area = CGRect(x: 40, y: 34, width: 560, height: 240)
    static let limit = 6

    private(set) var panes: [Pane] = []
    private(set) var focused: Int?
    private(set) var arrangement: Arrangement?
    private(set) var focusing = false
    private(set) var biggest: Int?
    private var layout = Layout<Int>()
    private var nextID = 0

    var isEmpty: Bool { panes.isEmpty }
    var isFull: Bool { panes.count >= Self.limit }

    func reset(count: Int) {
        arrangement = nil
        while panes.count > count { close() }
        while panes.count < count { open() }
        settle()
    }

    func open() {
        guard !isFull else { return }
        nextID += 1
        layout.insert(nextID, near: focused, in: Self.area)
        focused = nextID
        panes.append(Pane(id: nextID, frame: .zero))
        settle()
    }

    /// Closes the window in use; the one opened before it takes over.
    func close() {
        guard let id = focused else { return }
        layout.remove(id)
        panes.removeAll { $0.id == id }
        focused = panes.last?.id
        settle()
    }

    func retile() {
        layout.adopt(centres: Dictionary(uniqueKeysWithValues: panes.map { ($0.id, $0.frame.centre) }), in: Self.area)
        settle()
    }

    /// Lifts the last window out of its tile, like the app icon.
    func loosen() {
        guard let i = panes.indices.last else { return }
        focused = panes[i].id
        panes[i].frame = panes[i].frame.offsetBy(dx: 16, dy: 10)
        panes[i].tilt = 6
    }

    func focus(_ id: Int) {
        focused = id
        if let i = panes.firstIndex(where: { $0.id == id }) {
            panes[i].tilt = 0
            panes.append(panes.remove(at: i))
        }
    }

    /// Sends the window in use somewhere, as the real shortcuts do.
    func place(_ placement: Placement) {
        guard let i = panes.firstIndex(where: { $0.id == focused }) else { return }
        guard let frame = placement.frame(for: panes[i].frame, in: Self.area, gap: 10) else { return settle() } // Restore
        focus(panes[i].id)
        panes[panes.count - 1].frame = frame
    }

    func toggleFocus() {
        guard !focusing else { return settle() }
        focusing = true
        for i in panes.indices {
            if panes[i].id == focused {
                panes[i].frame = Self.area.insetBy(dx: 0, dy: 5).centredSquare(share: 1)
            } else {
                panes[i].hidden = true
            }
        }
    }

    /// Starts again with windows 1, 2 and 3, to match the numbers in a tree.
    func number() {
        layout = Layout(); panes = []; focused = nil; nextID = 0
        reset(count: 3)
    }

    /// The edit an agent would make to layout.json.
    func enlarge(_ id: Int) {
        let others = [1, 2, 3].filter { $0 != id }
        layout = Layout(root: .split(.leaf(id), .split(.leaf(others[0]), .leaf(others[1]))))
        biggest = id
        focused = id
        settle()
    }

    var treeText: String { (layout.root.flatMap { try? readableJSON($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "").trimmingCharacters(in: .newlines) }

    func drag(_ id: Int, to origin: CGPoint) {
        guard let i = panes.firstIndex(where: { $0.id == id }) else { return }
        let bounds = CGRect(origin: .zero, size: Guide.stage), size = panes[i].frame.size
        panes[i].frame.origin = CGPoint(x: min(max(origin.x, 12 - size.width / 2), bounds.maxX - size.width / 2 - 12),
                                        y: min(max(origin.y, 0), bounds.maxY - 40))
    }

    func show(_ arrangement: Arrangement) {
        reset(count: 3)
        self.arrangement = arrangement
        let a = Self.area
        let rects: [CGRect] = switch arrangement {
        case .writing: [CGRect(x: 0.2, y: 0, width: 0.6, height: 1), CGRect(x: 0, y: 0.12, width: 0.18, height: 0.76), CGRect(x: 0.82, y: 0.12, width: 0.18, height: 0.76)]
        case .coding: [CGRect(x: 0, y: 0, width: 0.6, height: 1), CGRect(x: 0.615, y: 0, width: 0.385, height: 0.62), CGRect(x: 0.615, y: 0.655, width: 0.385, height: 0.345)]
        }
        let ids = panes.map(\.id).sorted()
        for (id, rect) in zip(ids, rects) {
            let i = panes.firstIndex { $0.id == id }!
            panes[i].frame = rect.absolute(in: a)
        }
        focused = ids.first
    }

    private func settle() {
        focusing = false
        let frames = layout.frames(in: Self.area, gap: 10)
        for i in panes.indices {
            panes[i].frame = frames[panes[i].id] ?? panes[i].frame
            panes[i].tilt = 0
            panes[i].hidden = false
        }
    }
}

struct DemoDesktopView: View {
    let desktop: DemoDesktop
    let canDrag: Bool
    let numbered: Bool
    @State private var dragStart: (id: Int, origin: CGPoint)?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(desktop.panes) { pane in
                PaneView(focused: desktop.focused == pane.id, lines: pane.id, number: numbered ? pane.id : nil)
                    .frame(width: max(pane.frame.width, 1), height: max(pane.frame.height, 1))
                    .scaleEffect(pane.hidden ? 0.85 : 1)
                    .opacity(pane.hidden ? 0 : 1)
                    .rotationEffect(.degrees(pane.tilt))
                    .offset(x: pane.frame.minX, y: pane.frame.minY)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("stage")).onChanged { value in
                        if dragStart?.id != pane.id {
                            dragStart = (pane.id, pane.frame.origin)
                            desktop.focus(pane.id)
                        }
                        let start = dragStart!.origin
                        desktop.drag(pane.id, to: CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height))
                    }.onEnded { _ in dragStart = nil }, isEnabled: canDrag)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Demo window")
            }
        }
        .coordinateSpace(.named("stage"))
    }
}

/// A window reduced to a title bar and a few lines. The one in use is marigold.
private struct PaneView: View {
    let focused: Bool
    let lines: Int
    let number: Int?

    var body: some View {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill(focused ? Style.marigold : Style.porcelain)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { _ in Circle().fill(Style.ink.opacity(0.22)).frame(width: 7, height: 7) }
                    }
                    .padding(.bottom, 4)
                    ForEach(0..<3, id: \.self) { i in
                        Capsule().fill(Style.ink.opacity(0.1))
                            .frame(maxWidth: [110, 150, 80, 130, 95][(i + lines) % 5], maxHeight: 6)
                    }
                }
                .padding(12)
            }
            .overlay {
                if let number { Text("\(number)").font(.system(size: 44, weight: .bold)).foregroundStyle(Style.ink.opacity(0.75)) }
            }
            .clipShape(.rect(cornerRadius: 13, style: .continuous))
            .shadow(color: .black.opacity(focused ? 0.32 : 0.18), radius: focused ? 12 : 5, y: focused ? 6 : 2)
    }
}
