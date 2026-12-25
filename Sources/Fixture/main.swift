// Plain test windows, driven by commands on stdin:
//   open <title> | tab <title> <new> | close <title> | min <title> | unmin <title> | focus <title> | move <title> x y w h | list | keys (typed since last asked) | slow <ms> | quit
import AppKit

final class Fixture: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var windows: [String: NSWindow] = [:]
    var keys: [String] = []
    var slow = 0.0

    func applicationDidFinishLaunching(_ n: Notification) {
        for title in (ProcessInfo.processInfo.environment["FIXTURE_WINDOWS"] ?? "Launch").split(separator: ",") { open(String(title)) }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { self.keys.append($0.charactersIgnoringModifiers ?? ""); return nil }
        Thread.detachNewThread {
            while let line = readLine() { DispatchQueue.main.sync { self.run(line.split(separator: " ").map(String.init)) } }
        }
    }

    func open(_ title: String) {
        let w = NSWindow(contentRect: NSRect(x: 300 + windows.count * 40, y: 300, width: 500, height: 350),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = title; w.isReleasedWhenClosed = false; w.tabbingMode = .disallowed
        w.delegate = self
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
