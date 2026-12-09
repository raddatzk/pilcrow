import AppKit
import ApplicationServices
import Observation
import os

/// Accessibility trust ("Device Control and Data Access" on macOS 27, formerly
/// "Accessibility") and the way to get it.
///
/// Verified on macOS 27.2.1 (see spike/REPORT.md): there is no per-target-app key in the
/// SDK, the prompt from `AXIsProcessTrustedWithOptions` appears, and this single grant also
/// covers posting keyboard events.
public enum Permissions {
    /// Whether this process may use the Accessibility API.
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt if not yet trusted. Returns the current status.
    /// The prompt is asynchronous; poll `isTrusted` (see `PermissionMonitor`).
    @discardableResult
    public static func requestTrust() -> Bool {
        // String literal instead of kAXTrustedCheckOptionPrompt: the global is not
        // concurrency-safe in Swift 6.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Privacy & Security › Device Control and Data Access (formerly Accessibility).
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    @MainActor
    public static func openSystemSettings() {
        NSWorkspace.shared.open(settingsURL)
    }
}

/// Publishes trust changes. TCC sends no notification, so this polls while untrusted
/// (and slowly while trusted, to notice a revoked grant).
@MainActor
@Observable
public final class PermissionMonitor {
    public private(set) var isTrusted: Bool
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let onChange: @MainActor (Bool) -> Void
    @ObservationIgnored private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "me.raddatz.pilcrow", category: "permissions")

    public init(onChange: @escaping @MainActor (Bool) -> Void = { _ in }) {
        self.isTrusted = Permissions.isTrusted
        self.onChange = onChange
        schedule()
    }

    /// Re-check now (e.g. when the menu opens).
    public func refresh() {
        let now = Permissions.isTrusted
        guard now != isTrusted else { return }
        isTrusted = now
        log.info("accessibility trust changed: \(now, privacy: .public)")
        schedule()
        onChange(now)
    }

    private func schedule() {
        timer?.invalidate()
        let interval: TimeInterval = isTrusted ? 10 : 1
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }
}
