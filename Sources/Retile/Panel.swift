import SwiftUI
import TileCore

/// What the panel and guide show. AppDelegate keeps it up to date and does the work.
@Observable
final class Model {
    var allowed = false
    /// Whether animations can show windows rather than icons.
    var canShowWindows = false
    /// The display the settings window is on.
    var settingsScreen = ScreenShape()
    var config = Config()
    /// A mistake in one of the shared files, for the panel to point out.
    var fileError: String?
    var focusing = false
    var scratching = false
    var workspaces: [Workspace] = []
    /// The windows on screen when the panel opened.
    var current: [SavedDisplay] = []
    /// The window that actions apply to.
    var currentWindow: Int?
    /// Windows from front to back.
    var stacking: [Int] = []
    /// Where each window would go on retiling in each style, and where the current one would go on restoring, as fractions.
    var retiled: [TilingStyle: [Int: CGRect]] = [:]
    var restored: CGRect?
    struct Screen: Identifiable { let id: String, size: CGSize, isActive: Bool }
    var screens: [Screen] = []
    /// What the shortcuts do while the guide is showing them, so they work on the demo.
    struct Demo { var retile: (() -> Void)?, focus: (() -> Void)?, move: ((Placement) -> Void)? }
    @ObservationIgnored var demo: Demo?
}

/// The menu bar panel.
struct Panel: View {
    let model: Model
    unowned let app: AppDelegate
    @State private var pointed: Pointed?
    private let width: CGFloat = 348

    private var shortcuts: Shortcuts { model.config.shortcuts }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.allowed { 
                Wall(model: model, pointed: pointed, width: width, swap: app.swap) { id in app.dismissPanel(refocus: false) { app.activate(id) } }
             }
            VStack(alignment: .leading, spacing: 16) {
                if let error = model.fileError { mistake(error) }
                if model.allowed {
                    actions
                } else {
                    access
                }
                workspaces
            }
            .padding(16)
        }
        .frame(width: width)
    }

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { app.dismissPanel { app.retile() } } label: {
                    HStack {
                        Text("Retile Active Space")
                        Spacer()
                        Keys(shortcut: shortcuts.retile, onWall: true)
                    }
                }
                .buttonStyle(MainButton())
                .onHover { point($0, .retile(model.config.tilingStyle)) }
                .accessibilityLabel("Retile Active Space")
                appMenu
            }
            HStack(spacing: 5) {
                ForEach(TilingStyle.allCases, id: \.self) { style in
                    let isChosen = style == model.config.tilingStyle
                    Button { app.dismissPanel { app.retile(in: style) } } label: { StyleIcon(style: style) }
                        .buttonStyle(TileButton(isOn: isChosen))
                        .onHover { point($0, .retile(style)) }
                        .help(style.title)
                        .accessibilityLabel(style.title)
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
        }
        HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { model.focusing }, set: { _ in app.dismissPanel { app.toggleFocus() } })) {
                SwitchLabel(title: "Focus", detail: shortcuts.focus.symbols.joined(), symbol: "square.inset.filled")
            }
            .onHover { point($0, .focus) }
            .accessibilityLabel("Focus on current window")
            Toggle(isOn: Binding(get: { model.scratching }, set: { _ in app.dismissPanel { app.toggleScratch() } })) {
                SwitchLabel(title: "Scratch Screen", detail: model.config.scratchApps.isEmpty ? "Choose apps…" : shortcuts.scratch.symbols.joined(), symbol: "square.on.square")
            }
            .accessibilityLabel("Scratch Screen")
        }
        .toggleStyle(TileSwitch())
        Moves(shortcuts: shortcuts, pointed: pointed, point: point) { placement in
            // You rarely want just one step of these, so the panel stays for the next.
            if [.smaller, .larger].contains(placement) { app.resize(placement) } else { app.dismissPanel { app.move(to: placement) } }
        }
    }

    private func point(_ inside: Bool, _ target: Pointed) {
        if inside { pointed = target } else if pointed == target { pointed = nil }
    }

    /// Everything about the app rather than your windows.
    private var appMenu: some View {
        Menu {
            Button("Settings…") { app.dismissPanel(refocus: false) { app.showSettings() } }
            Divider()
            Button("Replay Guide") { app.dismissPanel(refocus: false) { app.replayGuide() } }
            Divider()
            Button("Show Files") { app.dismissPanel(refocus: false) { app.showFiles() } }
            Button("Copy Prompt for Agents") { app.copyAgentPrompt() }
            Divider()
            Button("Quit Retile") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "gearshape.fill").font(.system(size: 14))
        }
        .menuStyle(.button)
        .buttonStyle(SquareButton())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }

    private func mistake(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("A file has a mistake").fontWeight(.semibold)
            Text(error).font(.callout).lineLimit(5).textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Style.marigold.opacity(0.22), in: .rect(cornerRadius: 9, style: .continuous))
    }

    private var access: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Retile can’t move windows yet").font(.headline)
            Text("Turn on Retile in Accessibility settings to start tiling.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { app.dismissPanel(refocus: false) { app.askForAccess() } } label: {
                    Text("Open Accessibility Settings").frame(maxWidth: .infinity)
                }
                .buttonStyle(MainButton())
                appMenu
            }
        }
    }

    // MARK: Workspaces

    private var workspaces: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Workspaces").font(.headline)
                Spacer()
                Button { app.dismissPanel { app.saveWorkspace() } } label: { Label("Save", systemImage: "plus") }
                    .buttonStyle(QuietButton())
                    .padding(.trailing, -8)
                    .disabled(!model.allowed)
                    .help("Save these windows as a workspace (\(shortcuts.saveWorkspace.symbols.joined()))")
                    .accessibilityLabel("Save Workspace…")
            }
            if model.workspaces.isEmpty {
                Text("Save the windows you have open now, and bring them back in the same places later.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.workspaces.count > 5 {
                ScrollView { rows }.scrollIndicators(.never).frame(height: 268)
            } else {
                rows
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 2) {
            ForEach(Array(model.workspaces.enumerated()), id: \.element.id) { i, workspace in
                WorkspaceRow(workspace: workspace, shortcut: i < 9 ? shortcuts.workspace(i + 1) : nil, allowed: model.allowed, app: app)
            }
        }
        .padding(.horizontal, -8)
    }
}

/// Every place to send the current window: positions on the left, sizes on the right.
/// Pointing at one names it, shows its shortcut and previews it on the wall.
private struct Moves: View {
    let shortcuts: Shortcuts
    let pointed: Pointed?
    let point: (Bool, Pointed) -> Void
    let move: (Placement) -> Void

    private static let rows: [([Placement], [Placement])] = [
        ([.leftHalf, .rightHalf, .centerHalf, .topHalf, .bottomHalf], [.maximize, .almostMaximize]),
        ([.firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds], [.smaller, .larger]),
        ([.topLeft, .topRight, .bottomLeft, .bottomRight, .center], [.maximizeHeight, .restore]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if case .move(let placement) = pointed {
                    Text(placement.title)
                    Spacer()
                    if let shortcut = shortcuts.placements[placement] { Text(shortcut.symbols.joined()).foregroundStyle(.secondary) }
                } else {
                    Text("Move window").font(.headline)
                    Spacer()
                }
            }
            .frame(height: 16)
            VStack(spacing: 5) {
                ForEach(Self.rows, id: \.0) { positions, sizes in
                    HStack(spacing: 5) {
                        ForEach(positions, id: \.self, content: button)
                        Spacer().frame(width: 7)
                        ForEach(sizes, id: \.self, content: button)
                    }
                }
            }
        }
    }

    private func button(_ placement: Placement) -> some View {
        Button { move(placement) } label: { PlacementIcon(placement: placement) }
            .buttonStyle(TileButton())
            .onHover { point($0, .move(placement)) }
            .accessibilityLabel(placement.title)
    }
}

private struct SwitchLabel: View {
    let title: String, detail: String, symbol: String

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 15)).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1).fixedSize()
                Text(detail).font(.caption).opacity(0.72)
            }
        }
    }
}

/// A switch the size of a tile. Cobalt means on.
private struct TileSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            configuration.label
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        }
        .buttonStyle(Tile(isOn: configuration.isOn))
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }

    private struct Tile: ButtonStyle {
        let isOn: Bool
        @State private var hovering = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(isOn ? AnyShapeStyle(Style.cobaltLight) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.1 : 0.06)),
                            in: .rect(cornerRadius: 10, style: .continuous))
                .brightness(configuration.isPressed ? -0.06 : 0)
                .contentShape(.rect)
                .onHover { hovering = $0 }
        }
    }
}

private struct SquareButton: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.secondary)
            .frame(width: 34, height: 34)
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : hovering ? 0.1 : 0.06), in: .rect(cornerRadius: 9, style: .continuous))
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}

/// A small display with the window's share of it filled in.
private struct PlacementIcon: View {
    let placement: Placement
    private let size = CGSize(width: 24, height: 16)

    private var symbol: String? {
        switch placement {
        case .smaller: "minus"
        case .larger: "plus"
        case .restore: "arrow.uturn.backward"
        default: nil
        }
    }

    private var filled: CGRect {
        switch placement {
        case .almostMaximize: CGRect(x: 0.1, y: 0.12, width: 0.8, height: 0.76)
        case .maximizeHeight: CGRect(x: 0.28, y: 0, width: 0.44, height: 1)
        case .center: CGRect(x: 0.28, y: 0.27, width: 0.44, height: 0.46)
        default: placement.share(wide: true) ?? .zero
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3.5).fill(Color.primary.opacity(0.13))
            if let symbol {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold)).frame(width: size.width, height: size.height)
            } else {
                Rectangle().fill(Color.primary.opacity(0.75))
                    .frame(width: filled.width * size.width, height: filled.height * size.height)
                    .offset(x: filled.minX * size.width, y: filled.minY * size.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: 3.5))
        .foregroundStyle(.primary)
    }
}

/// A small display tiled in a style.
private struct StyleIcon: View {
    let style: TilingStyle
    private let size = CGSize(width: 32, height: 20)

    /// As many windows as it takes to tell the styles apart, opened one after another.
    private var tiles: [CGRect] {
        let count = [.columns: 3, .mainCenter: 5][style, default: 4]
        var layout = TileCore.Layout<Int>()
        for id in 0..<count { layout.insert(id, near: id - 1, in: CGRect(origin: .zero, size: size)) }
        let frames = layout.tiles(in: CGRect(origin: .zero, size: size), style: style)
        return layout.ids.compactMap { frames[$0] }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                RoundedRectangle(cornerRadius: 1.5).opacity(0.8)
                    .frame(width: tile.width - 1.5, height: tile.height - 1.5)
                    .offset(x: tile.minX + 0.75, y: tile.minY + 0.75)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

private struct TileButton: ButtonStyle {
    /// Cobalt means on.
    var isOn = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 30)
            .foregroundStyle(isOn && !hovering ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(hovering ? Style.marigold.opacity(configuration.isPressed ? 1 : 0.75) : isOn ? Style.cobaltLight : Color.primary.opacity(0.05),
                        in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}

private struct WorkspaceRow: View {
    let workspace: Workspace
    let shortcut: Shortcut?
    let allowed: Bool
    unowned let app: AppDelegate

    private var detail: String {
        let count = workspace.displays.reduce(0) { $0 + $1.windows.count }
        return count == 1 ? "1 window" : "\(count) windows"
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { app.dismissPanel { app.reload(workspace) } } label: {
                HStack(spacing: 10) {
                    LayoutPicture(displays: workspace.displays, height: 36, maxWidth: 88)
                        .frame(width: 88, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(workspace.name).lineLimit(1).truncationMode(.tail)
                        Text(detail).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let shortcut { Text(shortcut.symbols.joined()).foregroundStyle(.secondary).fixedSize() }
                }
            }
            .buttonStyle(QuietButton())
            .disabled(!allowed)
            .help("Reload “\(workspace.name)”")
            .accessibilityLabel("Reload \(workspace.name), \(detail)")

            Menu {
                Button("Replace with Current Layout") { app.dismissPanel { app.replace(workspace) } }.disabled(!allowed)
                Button("Rename…") { app.dismissPanel { app.rename(workspace) } }
                Divider()
                Button("Delete…", role: .destructive) { app.dismissPanel { app.delete(workspace) } }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 26, height: 26)
            .accessibilityLabel("More for \(workspace.name)")
        }
    }
}

/// Marigold: the one thing to do next.
struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(Style.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(Style.marigold.opacity(enabled ? 1 : 0.4), in: .rect(cornerRadius: 9, style: .continuous))
            .brightness(configuration.isPressed ? -0.08 : hovering && enabled ? 0.03 : 0)
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}

/// Plain until you point at it.
struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(!enabled ? 0 : configuration.isPressed ? 0.12 : hovering ? 0.07 : 0),
                        in: .rect(cornerRadius: 8, style: .continuous))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}
