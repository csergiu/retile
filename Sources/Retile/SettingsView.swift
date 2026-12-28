import SwiftUI
import TileCore

/// The settings window. Everything here is also in config.json, so changes made there show up at once.
struct SettingsView: View {
    let model: Model
    unowned let app: AppDelegate
    /// Values being dragged, saved when you let go.
    @State private var gap: Double?
    @State private var size: Config?
    @State private var dim: Double?

    private var focus: Shortcut { model.config.shortcuts.focus }

    var body: some View {
        Form {
            Section("Focus") {
                HStack(spacing: 14) {
                    ForEach(Config.FocusStyle.allCases, id: \.self) { style in
                        StyleChoice(style: style, config: shownSize, screen: model.settingsScreen, isChosen: model.config.focusStyle == style) { app.setFocusStyle(style) }
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 4)

                if model.config.focusStyle == .centered {
                    FocusSizer(config: shownSize, screen: model.settingsScreen) { size = $0 } commit: { new in
                        app.setFocusSize(width: new.focusWidth, height: new.focusHeight)
                        size = nil
                    }
                }
                if !model.canShowWindows {
                    LabeledContent {
                        Button("Allow…") { app.askForPictures() }
                    } label: {
                        Text("Show the window as it moves")
                        Text("Needs Screen Recording access. Until then you’ll see the app’s icon.")
                    }
                }
                Picker("Shortcut", selection: Binding(get: { powerKey }, set: { if let key = $0 { app.setPowerKey(key) } })) {
                    if powerKey == nil { Text(focus.symbols.joined()).tag(Shortcut.Modifier?.none) }
                    ForEach(Shortcut.powerKeys, id: \.modifier) { key in
                        Text("\(key.name) + \(focus.key.uppercased())").tag(Optional(key.modifier))
                    }
                }
            }
            Section("Scratch screen") {
                LabeledContent {
                    Menu("Add App") {
                        ForEach(app.appsForScratch, id: \.id) { other in Button(other.name) { app.addScratchApp(other.id) } }
                        Divider()
                        Button("Choose…") { app.chooseScratchApp() }
                    }
                    .fixedSize()
                } label: {
                    Text("Apps")
                    Text("\(model.config.shortcuts.scratch.symbols.joined()) brings them up over your windows.")
                }
                if !model.config.scratchApps.isEmpty {
                    LabeledContent {
                        HStack(spacing: 8) {
                            Text("Tile them").foregroundStyle(.primary)
                            Toggle("Tile them", isOn: Binding(get: { model.config.tileScratch }, set: { app.setTileScratch($0) })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        }
                    } label: {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 8), count: 6), alignment: .leading, spacing: 8) {
                            ForEach(model.config.scratchApps, id: \.self) { id in ScratchApp(id: id) { app.removeScratchApp(id) } }
                        }
                        .frame(width: 6 * 38 + 5 * 8)
                    }
                }
            }
            Section("Windows") {
                LabeledContent("Gap between windows") {
                    value("\(Int(gap ?? model.config.gap)) pt") {
                        Slider(value: Binding(get: { gap ?? model.config.gap }, set: { gap = $0.rounded() }), in: 0...40) { editing in
                            guard !editing, let new = gap else { return }
                            app.setGap(new)
                            gap = nil
                        }
                        .accessibilityLabel("Gap between windows")
                    }
                }
                Toggle(isOn: Binding(get: { model.config.dimOtherWindows }, set: { app.setDimming($0) })) {
                    Text("Dim other windows")
                    Text("Darkens everything except the window you’re using.")
                }
                if model.config.dimOtherWindows {
                    LabeledContent("Amount") {
                        value("\(Int((shownDim * 100).rounded()))%") {
                            Slider(value: Binding(get: { shownDim }, set: { dim = $0; app.previewDimming($0) }), in: 0.1...0.9) { editing in
                                guard !editing, let new = dim else { return }
                                app.setDimAmount((new * 100).rounded() / 100)
                                dim = nil
                            }
                            .accessibilityLabel("Dim amount")
                        }
                    }
                }
            }
            Section {
                Toggle("Open at login", isOn: Binding(get: { model.config.openAtLogin }, set: { app.setOpenAtLogin($0) }))
            }
        }
        .formStyle(.grouped)
        .tint(Style.cobaltLight)
        .scrollDisabled(true)
        .frame(width: 460)
        .fixedSize()
        .animation(.default, value: model.config.focusStyle)
        .animation(.default, value: model.config.dimOtherWindows)
        .animation(.default, value: model.config.scratchApps)
    }

    private var shownDim: Double { dim ?? model.config.dimAmount }
    private var shownSize: Config { size ?? model.config }

    /// The one key held for Focus, or nil if the shortcut was set to something else in config.json.
    private var powerKey: Shortcut.Modifier? {
        focus.modifiers.count == 1 ? focus.modifiers.first.flatMap { key in Shortcut.powerKeys.contains { $0.modifier == key } ? key : nil } : nil
    }

    private func value(_ text: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 10) {
            control().frame(width: 170)
            Text(text).monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
        }
    }
}

/// An app on the scratch screen. Pointing at it shows the button that takes it off.
private struct ScratchApp: View {
    let id: String
    let remove: () -> Void
    @State private var hovering = false

    private var name: String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path) } ?? id
    }

    var body: some View {
        Button(action: remove) {
            Group {
                if let icon = AppIcons.icon(for: id) { Image(nsImage: icon).resizable() } else { Image(systemName: "questionmark.app.dashed").resizable().padding(4).foregroundStyle(.secondary) }
            }
            .frame(width: 38, height: 38)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .gray)
                    .offset(x: 3, y: -3).opacity(hovering ? 1 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Remove \(name)")
        .accessibilityLabel("Remove \(name)")
    }
}

/// A picture of each way Focus can look on this display.
private struct StyleChoice: View {
    let style: Config.FocusStyle
    let config: Config
    let screen: ScreenShape
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        var config = config
        config.focusStyle = style
        return Button(action: choose) {
            VStack(spacing: 8) {
                ScreenPicture(screen: screen, config: config, fitting: CGSize(width: 190, height: 110), smallestGap: 4)
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(isChosen ? Style.cobaltLight : .clear, lineWidth: 2.5)
                    }
                Text(style == .centered ? "Centered" : "Full screen").fontWeight(isChosen ? .semibold : .regular)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style == .centered ? "Centered" : "Full screen")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
