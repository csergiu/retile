import Carbon.HIToolbox
import TileCore

/// Global shortcuts.
final class HotKeys {
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []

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
        for (i, shortcut) in shortcuts.enumerated() {
            let id = EventHotKeyID(signature: OSType(0x5254_494C), id: UInt32(i)) // "RTIL"
            let masks: [Shortcut.Modifier: Int] = [.ctrl: controlKey, .alt: optionKey, .shift: shiftKey, .cmd: cmdKey]
            let held = shortcut.keys.modifiers.reduce(0) { $0 | masks[$1]! }
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(shortcut.keys.keyCode), UInt32(held), id, GetApplicationEventTarget(), 0, &ref)
            if let ref { refs.append(ref); actions[id.id] = shortcut.action }
        }
    }
}
