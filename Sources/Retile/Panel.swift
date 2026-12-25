import SwiftUI
import TileCore

/// What the panel and guide show. AppDelegate keeps it up to date and does the work.
@Observable
final class Model {
    var allowed = false
    var config = Config()
    /// A mistake in one of the shared files, for the panel to point out.
    var fileError: String?
    var focusing = false
    var workspaces: [Workspace] = []
    /// The windows on screen when the panel opened.
    var current: [SavedDisplay] = []
    /// What the shortcuts do while the guide is showing them, so they work on the demo.
    struct Demo { var retile: (() -> Void)?, focus: (() -> Void)? }
    @ObservationIgnored var demo: Demo?
}

/// The menu bar panel.
struct Panel: View {
    let model: Model
    unowned let app: AppDelegate
    private let width: CGFloat = 348

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let error = model.fileError { mistake(error) }
            if model.allowed { space } else { access }
            workspaces
            Divider()
            HStack {
                Button("Guide") { app.dismissPanel { app.showGuide() } }
                Spacer()
                Button("Show Files") { app.dismissPanel(refocus: false) { app.showFiles() } }
                Spacer()
                Button("Quit Retile") { NSApp.terminate(nil) }
            }
            .buttonStyle(QuietButton())
            .padding(.horizontal, -8)
            .padding(.vertical, -6)
        }
        .padding(16)
        .frame(width: width)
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
            Button("Open Accessibility Settings") { app.dismissPanel(refocus: false) { app.askForAccess() } }
                .buttonStyle(MainButton())
        }
    }

    private var space: some View {
        VStack(alignment: .leading, spacing: 12) {
            LayoutPicture(displays: model.current, height: 160, maxWidth: width - 32)
                .frame(maxWidth: .infinity)
            Button { app.dismissPanel { app.retile() } } label: {
                HStack {
                    Text("Retile Active Space")
                    Spacer()
                    Keys(shortcut: model.config.shortcuts.retile, onWall: true)
                }
            }
            .buttonStyle(MainButton())
            .accessibilityLabel("Retile Active Space")
            Toggle(isOn: Binding(get: { model.focusing }, set: { _ in app.dismissPanel { app.toggleFocus() } })) {
                HStack {
                    Text("Focus on current window")
                    Spacer()
                    Text(model.config.shortcuts.focus.symbols.joined()).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .accessibilityLabel("Focus on current window")
            .controlSize(.small)
            .tint(Style.cobaltLight)
            Toggle(isOn: Binding(get: { model.config.tileAutomatically }, set: { app.setAutomatic($0) })) {
                Text("Tile automatically").frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .accessibilityLabel("Tile automatically")
            .controlSize(.small)
            .tint(Style.cobaltLight)
        }
    }

    private var workspaces: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Workspaces").font(.headline).padding(.bottom, 2)
            if model.workspaces.isEmpty {
                Text("Save the windows you have open now, and bring them back in the same places later.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
            } else if model.workspaces.count > 5 {
                ScrollView { rows }.scrollIndicators(.never).frame(height: 268)
            } else {
                rows
            }
            Button { app.dismissPanel { app.saveWorkspace() } } label: {
                HStack {
                    Image(systemName: "plus")
                    Text("Save Workspace…")
                    Spacer()
                    Keys(shortcut: model.config.shortcuts.saveWorkspace)
                }
            }
            .buttonStyle(QuietButton())
            .padding(.horizontal, -8)
            .disabled(!model.allowed)
            .accessibilityLabel("Save Workspace…")
        }
    }

    private var rows: some View {
        VStack(spacing: 2) {
            ForEach(Array(model.workspaces.enumerated()), id: \.element.id) { i, workspace in
                WorkspaceRow(workspace: workspace, shortcut: i < 9 ? model.config.shortcuts.workspace(i + 1) : nil, allowed: model.allowed, app: app)
            }
        }
        .padding(.horizontal, -8)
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
