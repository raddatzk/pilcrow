import AppKit
import Foundation
import MarkdownTriggerCore
import NotesAX
import Observation
import Permissions

/// App state: settings (persisted in UserDefaults), permission status, engine wiring.
@MainActor
@Observable
final class AppModel {
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            if !isEnabled { clearPause() }
            applyEnabled()
        }
    }

    /// Set while pilcrow is paused. Not saved: after a restart it works again.
    private(set) var pausedUntil: Date? { didSet { applyEnabled() } }

    private(set) var enabledBlockTriggers: Set<BlockTrigger> {
        didSet {
            let disabled = BlockTrigger.allCases.filter { !enabledBlockTriggers.contains($0) }.map(\.rawValue)
            defaults.set(disabled, forKey: Keys.disabledBlockTriggers)
            engine.detector.enabled = enabledBlockTriggers
        }
    }

    private(set) var enabledInlineTriggers: Set<InlineTrigger> {
        didSet {
            let disabled = InlineTrigger.allCases.filter { !enabledInlineTriggers.contains($0) }.map(\.rawValue)
            defaults.set(disabled, forKey: Keys.disabledInlineTriggers)
            engine.inlineDetector.enabled = enabledInlineTriggers
        }
    }

    var templatesEnabled: Bool {
        didSet {
            defaults.set(templatesEnabled, forKey: Keys.templatesEnabled)
            engine.templatesEnabled = templatesEnabled
        }
    }

    /// Mirrors the system's state; refreshed when the popover, the menu or Settings opens.
    private(set) var launchAtLogin = LoginItem.isEnabled
    private(set) var loginItemNeedsApproval = LoginItem.needsApproval
    private(set) var isNotesRunning = NotesApp.running != nil

    @ObservationIgnored let permissions: PermissionMonitor
    @ObservationIgnored private let engine = TriggerEngine()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let onboarding = OnboardingWindow()
    @ObservationIgnored private var pauseTimer: Timer?
    @ObservationIgnored private var wakeToken: NSObjectProtocol?

    private enum Keys {
        static let enabled = "enabled"
        static let disabledBlockTriggers = "disabledBlockTriggers"
        static let disabledInlineTriggers = "disabledInlineTriggers"
        static let templatesEnabled = "templatesEnabled"
        static let onboardingShown = "onboardingShown"
    }

    init() {
        defaults.register(defaults: [Keys.enabled: true, Keys.templatesEnabled: true])
        templatesEnabled = defaults.bool(forKey: Keys.templatesEnabled)
        isEnabled = defaults.bool(forKey: Keys.enabled)
        let disabled = Set((defaults.stringArray(forKey: Keys.disabledBlockTriggers) ?? []).compactMap(BlockTrigger.init(rawValue:)))
        enabledBlockTriggers = Set(BlockTrigger.allCases).subtracting(disabled)
        let disabledInline = Set((defaults.stringArray(forKey: Keys.disabledInlineTriggers) ?? []).compactMap(InlineTrigger.init(rawValue:)))
        enabledInlineTriggers = Set(InlineTrigger.allCases).subtracting(disabledInline)

        var startEngine: (@MainActor (Bool) -> Void)?
        permissions = PermissionMonitor { trusted in startEngine?(trusted) }

        engine.isEnabled = isEnabled
        engine.detector.enabled = enabledBlockTriggers
        engine.inlineDetector.enabled = enabledInlineTriggers
        engine.templatesEnabled = templatesEnabled
        startEngine = { [weak self] trusted in
            guard let self, isStarted else { return }
            trusted ? engine.start() : engine.stop()
        }
    }

    @ObservationIgnored private var isStarted = false

    /// Starts converting. Separate from `init`, so that RenderSelfTest can draw the views without it.
    func start() {
        isStarted = true
        // Timers stand still while the Mac sleeps: end a pause that ran out meanwhile.
        wakeToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedulePauseEnd() }
        }

        if permissions.isTrusted { engine.start() }

        // First launch, or the permission is missing: explain before macOS asks.
        if !permissions.isTrusted || !defaults.bool(forKey: Keys.onboardingShown) {
            defaults.set(true, forKey: Keys.onboardingShown)
            Task { @MainActor [weak self] in self?.showWelcome() }
        }
    }

    // MARK: On, off, paused

    /// Whether pilcrow converts right now (as soon as Notes is in front).
    var isActive: Bool { isEnabled && pausedUntil == nil && permissions.isTrusted }

    var statusText: String {
        if !permissions.isTrusted { return String(localized: "Needs Device Control") }
        if !isEnabled { return String(localized: "Off") }
        if let pausedUntil {
            return String(localized: "Paused until \(pausedUntil.formatted(date: .omitted, time: .shortened))")
        }
        return isNotesRunning ? String(localized: "On · working in Notes") : String(localized: "On · Notes isn’t open")
    }

    func pause(for duration: TimeInterval) {
        guard isEnabled else { return }
        pausedUntil = Date().addingTimeInterval(duration)
        schedulePauseEnd()
    }

    func pauseUntilTomorrow() {
        let calendar = Calendar.current
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) else { return }
        pause(for: tomorrow.timeIntervalSinceNow)
    }

    func resume() { clearPause() }

    private func clearPause() {
        pauseTimer?.invalidate()
        pauseTimer = nil
        if pausedUntil != nil { pausedUntil = nil }
    }

    /// Ends the pause now if its time has passed, else sets the timer for the time that is left.
    private func schedulePauseEnd() {
        pauseTimer?.invalidate()
        guard let pausedUntil else { return }
        let left = pausedUntil.timeIntervalSinceNow
        guard left > 0 else { return clearPause() }
        pauseTimer = Timer.scheduledTimer(withTimeInterval: left, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedulePauseEnd() }
        }
    }

    private func applyEnabled() { engine.isEnabled = isEnabled && pausedUntil == nil }

    // MARK: Triggers

    func isEnabled(_ trigger: BlockTrigger) -> Bool { enabledBlockTriggers.contains(trigger) }

    func setEnabled(_ trigger: BlockTrigger, _ on: Bool) {
        if on { enabledBlockTriggers.insert(trigger) } else { enabledBlockTriggers.remove(trigger) }
    }

    func isEnabled(_ trigger: InlineTrigger) -> Bool { enabledInlineTriggers.contains(trigger) }

    func setEnabled(_ trigger: InlineTrigger, _ on: Bool) {
        if on { enabledInlineTriggers.insert(trigger) } else { enabledInlineTriggers.remove(trigger) }
    }

    func setLaunchAtLogin(_ on: Bool) {
        LoginItem.setEnabled(on)
        refreshLoginItem()
    }

    private func refreshLoginItem() {
        launchAtLogin = LoginItem.isEnabled
        loginItemNeedsApproval = LoginItem.needsApproval
    }

    func refreshSystemState() {
        refreshLoginItem()
        isNotesRunning = NotesApp.running != nil
        permissions.refresh()
    }

    var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    func openTemplatesFolder() {
        engine.templates.ensureFolder()
        NSWorkspace.shared.open(engine.templates.folder)
    }

    func templateNames() -> [String] {
        engine.templates.templates().map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func showWelcome() {
        onboarding.show(model: self)
    }

    func requestPermission() {
        Permissions.requestTrust()
        Permissions.openSystemSettings()
    }
}
