import AppKit
import Observation
import Sparkle
import os

/// Self-updates through Sparkle 2 (docs/RELEASE.md, "Self-updates"): the appcast on the latest
/// GitHub release (`SUFeedURL`), checked once a day unless switched off, and "Check for Updates…".
/// A Homebrew install updates the same way (the cask says `auto_updates true`). Debug builds and
/// builds without a public EdDSA key in Info.plist (`SUPublicEDKey`) leave the updater off.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private let log = Logger(subsystem: Log.subsystem, category: "updates")

    /// Whether this build can update itself at all.
    let isAvailable: Bool
    /// False while a check or an update is under way.
    private(set) var canCheck = false

    private init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        // Debug builds (`make build`, `make run`) never update: Sparkle would replace build/pilcrow.app
        // with the latest release.
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        isAvailable = !key.isEmpty && !isDebug
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        guard isAvailable else {
            log.info("updates off: \(isDebug ? "debug build" : "no SUPublicEDKey in this build", privacy: .public)")
            return
        }
        controller.startUpdater()
        canCheck = controller.updater.canCheckForUpdates
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, change in
            let can = change.newValue ?? false
            Task { @MainActor in self?.canCheck = can }
        }
    }

    func checkForUpdates() {
        guard isAvailable else { return }
        // Without a window the app isn't active, and Sparkle's window would open behind others.
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    var lastCheck: Date? { controller.updater.lastUpdateCheckDate }

    /// The daily check, a Sparkle setting (kept in the user defaults by Sparkle).
    var checksAutomatically: Bool {
        get { access(keyPath: \.checksAutomatically); return controller.updater.automaticallyChecksForUpdates }
        set {
            withMutation(keyPath: \.checksAutomatically) { controller.updater.automaticallyChecksForUpdates = newValue }
        }
    }
}
