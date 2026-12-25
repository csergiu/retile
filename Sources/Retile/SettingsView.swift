import SwiftUI
import TileCore

/// The settings window. Everything here is also in config.json, so changes made there show up at once.
struct SettingsView: View {
    let model: Model
    unowned let app: AppDelegate
    /// Values being dragged, saved when you let go.
    @State private var gap: Double?
    @State private var height: Double?
    @State private var dim: Double?

    private var focus: Shortcut { model.config.shortcuts.focus }

    var body: some View {
        Form {
            Section("Focus") {
                HStack(spacing: 14) {
                    ForEach(Config.FocusStyle.allCases, id: \.self) { style in
                        StyleChoice(style: style, height: shownHeight, isChosen: model.config.focusStyle == style) { app.setFocusStyle(style) }
                    }
                }
                .padding(.vertical, 4)

                if model.config.focusStyle == .centered {
                    LabeledContent("Size") {
                        value("\(Int((shownHeight * 100).rounded()))%") {
                            Slider(value: Binding(get: { shownHeight }, set: { height = $0 }), in: 0.4...1) { editing in
                                guard !editing, let new = height else { return }
                                app.setFocusHeight((new * 100).rounded() / 100)
                                height = nil
                            }
                            .accessibilityLabel("Focus size")
                        }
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
            Section("Windows") {
                Toggle("Tile automatically", isOn: Binding(get: { model.config.tileAutomatically }, set: { app.setAutomatic($0) }))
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
            }
            Section {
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
    }

    private var shownDim: Double { dim ?? model.config.dimAmount }
    private var shownHeight: Double { height ?? model.config.focusHeight }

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

/// A picture of each way Focus can look, on its dark stage.
private struct StyleChoice: View {
    let style: Config.FocusStyle
    let height: CGFloat
    let isChosen: Bool
    let choose: () -> Void

    private static let screen = CGRect(x: 0, y: 0, width: 190, height: 96)

    var body: some View {
        var config = Config()
        config.focusStyle = style
        config.focusHeight = height
        config.gap = 6
        let window = config.focusFrame(in: Self.screen)
        return Button(action: choose) {
            VStack(spacing: 8) {
                ZStack {
                    Rectangle().fill(Style.stage)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Style.marigold)
                        .frame(width: window.width, height: window.height)
                }
                .frame(width: Self.screen.width, height: Self.screen.height)
                .clipShape(.rect(cornerRadius: 9, style: .continuous))
                .padding(3)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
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
