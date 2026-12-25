import ServiceManagement
import TileCore

/// Whether macOS opens Retile at login. macOS keeps this, and you can also change it in System Settings.
enum LoginItem {
    #if DEBUG
    /// Test builds share the app's bundle ID, so they only pretend.
    private static var pretend = false
    static var isOn: Bool { pretend }
    static func set(_ on: Bool) throws { pretend = on }
    #else
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) throws {
        guard on != isOn else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch where SMAppService.mainApp.status != .requiresApproval {
            throw FileError("macOS wouldn’t change whether Retile opens at login. \(error.localizedDescription)")
        } catch {}
        if on && !isOn { throw FileError("Turn on Retile in System Settings > General > Login Items to open it at login.") }
    }
    #endif
}
