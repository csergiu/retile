import SwiftUI
import TileCore

/// The first-run guide: a small desktop that behaves like the real one.
struct Guide: View {
    enum Page: Int, CaseIterable { case welcome, access, tiling, moving, focus, workspaces, agents }

    static let size = CGSize(width: 640, height: 580)
    static let stage = CGSize(width: 640, height: 350)

    let model: Model
    unowned let app: AppDelegate
    @State private var page = Page.welcome
    @State private var desktop = DemoDesktop()
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            stage
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(detail)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if page == .agents {
                    Button(copied ? "Copied" : "Copy a Prompt for Your Agent") {
                        app.copyAgentPrompt()
                        copied = true
                    }
                    .buttonStyle(QuietButton())
                    .foregroundStyle(Style.cobaltLight)
                    .fontWeight(.semibold)
                    .padding(.leading, -8)
                }
                Spacer(minLength: 0)
                footer
            }
            .padding(EdgeInsets(top: 26, leading: 36, bottom: 26, trailing: 36))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: page) { await enter() }
        .onDisappear { model.demo = nil }
    }

    private var title: String {
        switch page {
        case .welcome: "Welcome to Retile"
        case .access: model.allowed ? "Retile can move your windows" : "Let Retile move your windows"
        case .tiling: "New windows make room"
        case .moving: "Move anything, any time"
        case .focus: "One window, nothing else"
        case .workspaces: "Keep the layouts you like"
        case .agents: "Hand it to your agent"
        }
    }

    private var detail: String {
        switch page {
        case .welcome: "Your windows share the screen without being stuck in place. Here’s how it works, in about a minute."
        case .access:
            model.allowed ? "Accessibility access is on, so you’re ready to tile."
                : "macOS asks for Accessibility access before an app can resize windows. Retile uses it to see which windows are open and to move them, and nothing else."
        case .tiling: "Each new window takes half of the one you’re using, shown here in yellow. Close it and the space goes back."
        case .moving: "Drag a window or snap it with a shortcut, and it stays there. Retile to put everything back in place. Drop one on another first and they swap."
        case .focus: "Focus centers the window you’re using and hides the rest. Turn it off and everything goes back where it was. To fill the screen instead, look in Settings."
        case .workspaces: "Press \(keys(\.saveWorkspace)) to save your windows as a workspace, and \(keys(\.reloadWorkspace)) to bring the first one back. Apps that aren’t running will open."
        case .agents: "Your windows, workspaces and settings are plain files in ~/.config/retile. Any agent that can edit files can change them, and Retile applies each change as it’s saved."
        }
    }

    private func keys(_ shortcut: KeyPath<Shortcuts, Shortcut>) -> String { model.config.shortcuts[keyPath: shortcut].symbols.joined() }

    // MARK: Stage

    private var stage: some View {
        ZStack(alignment: .bottom) {
            Style.wall
            DemoDesktopView(desktop: desktop, canDrag: page == .moving, numbered: page == .agents)
                .offset(y: page == .welcome || page == .access ? 21 : 0) // centred when there are no controls
                .opacity(page == .access ? 0.22 : 1)
                .allowsHitTesting(page == .moving)
            controls.padding(.bottom, 22)
            if page == .access { AccessRow(allowed: model.allowed).frame(maxHeight: .infinity) }
        }
        .frame(width: Self.stage.width, height: Self.stage.height)
        .clipped()
    }

    @ViewBuilder private var controls: some View {
        switch page {
        case .tiling:
            StageBar {
                Button("Open a Window") { move { desktop.open() } }.disabled(desktop.isFull)
                Button("Close a Window") { move { desktop.close() } }.disabled(desktop.isEmpty)
            }
        case .moving:
            StageBar {
                ForEach([Placement.leftHalf, .center], id: \.self) { placement in
                    Button { move { desktop.place(placement) } } label: {
                        HStack(spacing: 10) {
                            Text(placement.title)
                            if let shortcut = model.config.shortcuts.placements[placement] { Keys(shortcut: shortcut, onWall: true) }
                        }
                    }
                    .accessibilityLabel("\(placement.title) in the demo")
                }
                Button { move { desktop.retile() } } label: {
                    HStack(spacing: 10) { Text("Retile"); Keys(shortcut: model.config.shortcuts.retile, onWall: true) }
                }
                .accessibilityLabel("Retile the demo")
            }
        case .focus:
            StageBar {
                Button { move { desktop.toggleFocus() } } label: {
                    HStack(spacing: 10) { Text("Focus"); Keys(shortcut: model.config.shortcuts.focus, onWall: true) }
                }
                .buttonStyle(StageButton(selected: desktop.focusing))
                .accessibilityLabel("Focus the demo")
            }
        case .agents:
            StageBar {
                Text(desktop.treeText).font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(Style.ink).padding(.horizontal, 12)
                Button("“Make 1 the big one”") { move { desktop.enlarge(1) } }.buttonStyle(StageButton(selected: desktop.biggest == 1))
                Button("“Make 3 the big one”") { move { desktop.enlarge(3) } }.buttonStyle(StageButton(selected: desktop.biggest == 3))
            }
        case .workspaces:
            StageBar {
                ForEach(DemoDesktop.Arrangement.allCases, id: \.self) { arrangement in
                    Button(arrangement.rawValue) { move { desktop.show(arrangement) } }
                        .buttonStyle(StageButton(selected: desktop.arrangement == arrangement))
                        .accessibilityAddTraits(desktop.arrangement == arrangement ? .isSelected : [])
                }
            }
        default: EmptyView()
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Page.allCases, id: \.self) { p in
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(p == page ? Style.cobaltLight : Color.primary.opacity(0.15))
                        .frame(width: p == page ? 20 : 9, height: 9)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(page.rawValue + 1) of \(Page.allCases.count)")
            Spacer()
            if page != .welcome { Button("Back") { turn(-1) }.buttonStyle(QuietButton()) }
            if page == .access && !model.allowed {
                Button("Not Now") { turn(1) }.buttonStyle(QuietButton())
                Button("Open Settings") { app.askForAccess() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            } else if page == .agents {
                Button("Start Tiling") { app.finishGuide() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            } else {
                Button("Continue") { turn(1) }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 14))
    }

    private func turn(_ step: Int) {
        guard let next = Page(rawValue: page.rawValue + step) else { return }
        move { page = next }
    }

    private func move(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8), change)
    }

    /// Sets the desktop up for the page.
    private func enter() async {
        model.demo = switch page {
        case .moving: .init(retile: { move { desktop.retile() } }, move: { p in move { desktop.place(p) } })
        case .focus: .init(focus: { move { desktop.toggleFocus() } })
        default: nil
        }
        copied = false
        switch page {
        case .welcome:
            // Builds the app icon: tiles arrive one by one, then the last one comes loose.
            desktop.reset(count: reduceMotion ? 3 : 0)
            if !reduceMotion {
                for _ in 0..<3 {
                    try? await Task.sleep(for: .milliseconds(380))
                    if Task.isCancelled { return }
                    move { desktop.open() }
                }
                try? await Task.sleep(for: .milliseconds(600))
            }
            if Task.isCancelled { return }
            move { desktop.loosen() }
        case .access: move { desktop.retile() }
        case .tiling: move { desktop.reset(count: 1) }
        case .moving: move { desktop.reset(count: 3); desktop.loosen() }
        case .focus: move { desktop.reset(count: 3) }
        case .workspaces: move { desktop.show(.writing) }
        case .agents: move { desktop.number(); desktop.enlarge(1) }
        }
    }
}

/// Mirrors the switch to look for in System Settings.
private struct AccessRow: View {
    let allowed: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
            Text("Retile").font(.system(size: 17, weight: .medium)).foregroundStyle(Style.ink)
            Spacer()
            Capsule()
                .fill(allowed ? Color.green : Style.ink.opacity(0.18))
                .frame(width: 46, height: 27)
                .overlay(alignment: allowed ? .trailing : .leading) {
                    Circle().fill(.white).padding(3).shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.75), value: allowed)
        }
        .padding(.horizontal, 18)
        .frame(width: 380, height: 76)
        .background(Style.porcelain, in: .rect(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Accessibility access is \(allowed ? "on" : "off")")
    }
}

private struct StageBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 4) { content }
            .buttonStyle(StageButton())
            .padding(4)
            .background(Style.porcelain, in: .rect(cornerRadius: 13, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 12, y: 5)
    }
}

private struct StageButton: ButtonStyle {
    var selected = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Style.ink.opacity(enabled ? 1 : 0.35))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(selected ? Style.marigold : Style.ink.opacity(!enabled ? 0 : configuration.isPressed ? 0.16 : hovering ? 0.08 : 0),
                        in: .rect(cornerRadius: 9, style: .continuous))
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}
