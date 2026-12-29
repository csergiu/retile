// Plain test windows, driven by commands on stdin:
//   open <title> | tab <title> <new> | close <title> | min <title> | unmin <title> | focus <title> | move <title> x y w h | least <title> w h (smallest size) | space <title> <id> | dialog (open one, or close it) | list | keys (typed since last asked) | slow <ms> | quit
import AppKit

final class Fixture: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var windows: [String: NSWindow] = [:]
    var keys: [String] = []
    var slow = 0.0
    var dialog: NSOpenPanel?

    func applicationDidFinishLaunching(_ n: Notification) {
        // `defaults write local.retile-fixture windows ""` starts it empty, and `menu -bool NO` leaves out New Window.
        let defaults = UserDefaults.standard
        let titles = ProcessInfo.processInfo.environment["FIXTURE_WINDOWS"] ?? defaults.string(forKey: "windows") ?? "Launch"
        for title in titles.split(separator: ",") { open(String(title)) }
        if defaults.object(forKey: "menu") as? Bool ?? true {
            let bar = NSMenu(), file = NSMenu(title: "File")
            file.addItem(withTitle: "New Window", action: #selector(newWindow), keyEquivalent: "").target = self
            for menu in [NSMenu(title: "Fixture"), file] { let item = NSMenuItem(); item.submenu = menu; bar.addItem(item) }
            NSApp.mainMenu = bar
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { self.keys.append($0.charactersIgnoringModifiers ?? ""); return nil }
        Thread.detachNewThread {
            while let line = readLine() { DispatchQueue.main.sync { self.run(line.split(separator: " ").map(String.init)) } }
        }
    }

    @objc func newWindow() { open("New\(windows.count)") }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if windows.isEmpty { open("Reopened") }
        return false
    }

    func open(_ title: String) {
        let w = NSWindow(contentRect: NSRect(x: 300 + windows.count * 40, y: 300, width: 500, height: 350),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = title; w.isReleasedWhenClosed = false; w.tabbingMode = .disallowed
        w.delegate = self
        // Enough content to see how it behaves while the window changes size.
        let text = NSTextField(wrappingLabelWithString: (1...60).map { "\(title) line \($0). The quick brown fox jumps over the lazy dog, again and again." }.joined(separator: " "))
        text.font = .systemFont(ofSize: 22)
        let done = NSButton(title: "Done", target: nil, action: nil), view = NSView()
        [text, done].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; view.addSubview($0) }
        text.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        text.setContentCompressionResistancePriority(.init(1), for: .vertical)
        NSLayoutConstraint.activate([
            text.topAnchor.constraint(equalTo: view.topAnchor, constant: 24), text.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            text.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24), text.bottomAnchor.constraint(lessThanOrEqualTo: done.topAnchor, constant: -12),
            done.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20), done.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
        ])
        w.contentView = view
        w.makeKeyAndOrderFront(nil); windows[title] = w
    }

    func windowDidResize(_ notification: Notification) { if slow > 0 { Thread.sleep(forTimeInterval: slow) } }

    func run(_ c: [String]) {
        guard let command = c.first else { return }
        let w = c.count > 1 ? windows[c[1]] : nil
        switch command {
        case "open": open(c[1])
        case "tab": // tab <existing> <new>: adds a native tab and selects it
            open(c[2]); let tab = windows[c[2]]!
            tab.orderOut(nil); w?.tabbingMode = .preferred; tab.tabbingMode = .preferred
            w?.addTabbedWindow(tab, ordered: .above); tab.makeKeyAndOrderFront(nil)
        case "close": w?.close(); windows[c[1]] = nil
        case "min": w?.miniaturize(nil)
        case "unmin": w?.deminiaturize(nil)
        case "focus": NSApp.activate(ignoringOtherApps: true); w?.makeKeyAndOrderFront(nil)
        case "move":
            let v = c[2...5].map { Double($0)! }, top = NSScreen.screens[0].frame.maxY
            w?.setFrame(NSRect(x: v[0], y: top - v[1] - v[3], width: v[2], height: v[3]), display: true)
        case "dialog": if let dialog { dialog.cancel(nil); self.dialog = nil } else { dialog = NSOpenPanel(); dialog!.begin { _ in } }
        case "least": w?.contentMinSize = NSSize(width: Double(c[2])!, height: Double(c[3])!)
        case "space": // space <title> <id>: sends its own window to another Space
            typealias Move = @convention(c) (Int32, CFArray, UInt64) -> Void
            typealias Connection = @convention(c) () -> Int32
            let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
            let connection = unsafeBitCast(dlsym(library, "SLSMainConnectionID"), to: Connection.self)()
            unsafeBitCast(dlsym(library, "SLSMoveWindowsToManagedSpace"), to: Move.self)(connection, [w!.windowNumber] as CFArray, UInt64(c[2])!)
        case "list":
            let top = NSScreen.screens[0].frame.maxY
            for (t, w) in windows.sorted(by: { $0.key < $1.key }) {
                print("  \(t): \(Int(w.frame.minX)),\(Int(top - w.frame.maxY)) \(Int(w.frame.width))x\(Int(w.frame.height))\(w.isMiniaturized ? " min" : "")")
            }
            print("  --"); fflush(stdout)
        case "slow": slow = Double(c[1])! / 1000 // milliseconds each resize takes, like a heavy app
        case "keys": print("  keys: \(keys.joined())\n  --"); fflush(stdout); keys = []
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }
}
let app = NSApplication.shared, fixture = Fixture()
app.delegate = fixture
app.setActivationPolicy(.regular)
app.run()
