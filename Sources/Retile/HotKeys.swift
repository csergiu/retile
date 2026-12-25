import Carbon.HIToolbox

/// Global shortcuts. All use Control-Option-Command.
final class HotKeys {
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []

    static let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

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
    func set(_ shortcuts: [(key: Int, action: () -> Void)]) {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; actions = [:]
        for (i, shortcut) in shortcuts.enumerated() {
            let id = EventHotKeyID(signature: OSType(0x5254_494C), id: UInt32(i)) // "RTIL"
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(shortcut.key), UInt32(controlKey | optionKey | cmdKey), id, GetApplicationEventTarget(), 0, &ref)
            if let ref { refs.append(ref); actions[id.id] = shortcut.action }
        }
    }
}
