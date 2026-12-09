import Foundation
import ServiceManagement
import os

/// Launch at Login through `SMAppService.mainApp` (macOS 13+): registers the app itself, no
/// helper bundle. The user can also switch it off in System Settings › General › Login
/// Items, so the state is always read from the system, never cached.
@MainActor
enum LoginItem {
    private static let log = Logger(subsystem: Log.subsystem, category: "login-item")

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// The system wants the user to confirm in System Settings.
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func setEnabled(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log.error("launch at login \(on ? "on" : "off", privacy: .public) failed: \(String(describing: error), privacy: .public)")
        }
        if needsApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
