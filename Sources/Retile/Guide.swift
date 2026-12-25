import SwiftUI
import TileCore

/// The first-run guide: a small desktop that behaves like the real one.
struct Guide: View {
    enum Page: Int, CaseIterable { case welcome, access, tiling, moving, workspaces }

    static let size = CGSize(width: 640, height: 580)
    static let stage = CGSize(width: 640, height: 350)

    let model: Model
    unowned let app: AppDelegate
    @State private var page = Page.welcome
    @State private var desktop = DemoDesktop()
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
                Spacer(minLength: 0)
                footer
            }
            .padding(EdgeInsets(top: 26, leading: 36, bottom: 26, trailing: 36))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: page) { await enter() }
        .onDisappear { model.retileDemo = nil }
    }

    private var title: String {
        switch page {
        case .welcome: "Welcome to Retile"
        case .access: model.allowed ? "Retile can move your windows" : "Let Retile move your windows"
        case .tiling: "New windows make room"
        case .moving: "Move anything, any time"
        case .workspaces: "Keep the layouts you like"
        }
    }

    private var detail: String {
        switch page {
        case .welcome: "Your windows share the screen without being stuck in place. Here’s how it works, in about a minute."
        case .access:
            model.allowed ? "Accessibility access is on, so you’re ready to tile."
                : "macOS asks for Accessibility access before an app can resize windows. Retile uses it to see which windows are open and to move them, and nothing else."
        case .tiling: "Each new window takes half of the one you’re using, shown here in yellow. Close it and the space goes back."
        case .moving: "Windows stay where you drop them. Drag one, then retile to put everything back in place. Drop it on another window first and they swap."
        case .workspaces: "Press ⌃⌥⌘S to save your windows as a workspace, and ⌃⌥⌘1 to ⌃⌥⌘9 to bring one back. Apps that aren’t running will open."
        }
    }

    // MARK: Stage

    private var stage: some View {
        ZStack(alignment: .bottom) {
            Style.wall
            DemoDesktopView(desktop: desktop, canDrag: page == .moving)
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
                Button { move { desktop.retile() } } label: {
                    HStack(spacing: 10) { Text("Retile"); Keys(key: "T", onWall: true) }
                }
                .accessibilityLabel("Retile the demo")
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
            } else if page == .workspaces {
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
        model.retileDemo = page == .moving ? { move { desktop.retile() } } : nil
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
        case .workspaces: move { desktop.show(.writing) }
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
