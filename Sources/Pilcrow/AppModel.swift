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

    @ObservationIgnored let permissions: PermissionMonitor
    @ObservationIgnored private let engine = TriggerEngine()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let log = Logger(subsystem: Log.subsystem, category: "app")

    private enum Keys {
        static let enabled = "enabled"
        static let disabledBlockTriggers = "disabledBlockTriggers"
        static let disabledInlineTriggers = "disabledInlineTriggers"
        static let templatesEnabled = "templatesEnabled"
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

        if permissions.isTrusted {
            engine.start()
        } else {
            log.info("not trusted yet, prompting")
            Permissions.requestTrust()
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

    func openTemplatesFolder() {
        engine.templates.ensureFolder()
        NSWorkspace.shared.open(engine.templates.folder)
    }

    func requestPermission() {
        Permissions.requestTrust()
        Permissions.openSystemSettings()
    }
}
