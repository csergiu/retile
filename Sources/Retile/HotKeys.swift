import AppKit
import Carbon.HIToolbox
import TileCore

/// Global shortcuts.
final class HotKeys {
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private let sided = SidedKeys()

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            Unmanaged<HotKeys>.fromOpaque(context!).takeUnretainedValue().actions[id.id]?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// Replaces every shortcut.
    func set(_ shortcuts: [(keys: Shortcut, action: () -> Void)]) {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; actions = [:]
        sided.set(shortcuts.filter(\.keys.hasSide))
        for (i, shortcut) in shortcuts.enumerated() where !shortcut.keys.hasSide {
            let id = EventHotKeyID(signature: OSType(0x5254_494C), id: UInt32(i)) // "RTIL"
            let masks: [Shortcut.Modifier: Int] = [.ctrl: controlKey, .alt: optionKey, .shift: shiftKey, .cmd: cmdKey]
            let held = shortcut.keys.modifiers.reduce(0) { $0 | (masks[$1] ?? 0) }
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(shortcut.keys.keyCode), UInt32(held), id, GetApplicationEventTarget(), 0, &ref)
            if let ref { refs.append(ref); actions[id.id] = shortcut.action }
        }
    }
}

/// Shortcuts that care whether the left or right key is held, which macOS's own hot keys can't tell.
/// Listens to key presses on its own thread, so a busy app never holds up typing. It compares each press with the
/// shortcuts and lets everything else through; nothing is kept.
private final class SidedKeys {
    private let lock = NSLock()
    private var shortcuts: [(keys: Shortcut, action: () -> Void)] = []
    private var tap: CFMachPort?

    func set(_ shortcuts: [(keys: Shortcut, action: () -> Void)]) {
        lock.withLock { self.shortcuts = shortcuts }
        if tap == nil, !shortcuts.isEmpty { listen() }
        if let tap { CGEvent.tapEnable(tap: tap, enable: !shortcuts.isEmpty) }
    }

    private func listen() {
        let callback: CGEventTapCallBack = { _, type, event, context in
            Unmanaged<SidedKeys>.fromOpaque(context!).takeUnretainedValue().handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        self.tap = tap
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.name = "Retile keys"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Returns true to keep the key press from reaching other apps.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout {
            // Only while still allowed: listening without permission would block the keyboard.
            if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type == .keyDown else { return false }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode)), flags = event.flags.rawValue
        guard let match = lock.withLock({ shortcuts.first { $0.keys.matches(keyCode: code, flags: flags) } }) else { return false }
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { DispatchQueue.main.async(execute: match.action) }
        return true
    }
}
