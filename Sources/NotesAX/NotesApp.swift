import AppKit

/// Locating the Notes app.
public enum NotesApp {
    public static let bundleIdentifier = "com.apple.Notes"

    public static var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .first { !$0.isTerminated }
    }

    @MainActor public static var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleIdentifier
    }

    public static var bundleURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    /// The application element of the running Notes process.
    public static func applicationElement() throws -> AXElement {
        guard let app = running else { throw NotesAXError.notesNotRunning }
        return .application(pid: app.processIdentifier)
    }
}
