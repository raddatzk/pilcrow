import AppKit
import Foundation
import MarkdownTriggerCore
import Observation
import Permissions
import os

/// App state: settings (persisted in UserDefaults), permission status, engine wiring.
@MainActor
@Observable
final class AppModel {
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            engine.isEnabled = isEnabled
        }
    }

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
        engine.templatesEnabled = templatesEnabled
        }
    }

    var templatesEnabled: Bool {
        didSet {
            defaults.set(templatesEnabled, forKey: Keys.templatesEnabled)
            engine.templatesEnabled = templatesEnabled
        }
    }

    /// Mirrors the system's login item state; refreshed when the menu opens.
    private(set) var launchAtLogin = LoginItem.isEnabled

    @ObservationIgnored let permissions: PermissionMonitor
    @ObservationIgnored private let engine = TriggerEngine()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let onboarding = OnboardingWindow()
    @ObservationIgnored private let log = Logger(subsystem: Log.subsystem, category: "app")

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
        startEngine = { [engine] trusted in trusted ? engine.start() : engine.stop() }

        if permissions.isTrusted { engine.start() }

        // First launch, or the permission is missing: explain before macOS asks.
        if !permissions.isTrusted || !defaults.bool(forKey: Keys.onboardingShown) {
            defaults.set(true, forKey: Keys.onboardingShown)
            Task { @MainActor [weak self] in self?.showWelcome() }
        }
    }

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
        launchAtLogin = LoginItem.isEnabled
    }

    func refreshSystemState() {
        launchAtLogin = LoginItem.isEnabled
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

    func showWelcome() {
        onboarding.show(model: self)
    }

    func requestPermission() {
        Permissions.requestTrust()
        Permissions.openSystemSettings()
    }
}
