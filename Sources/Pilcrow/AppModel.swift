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

    @ObservationIgnored let permissions: PermissionMonitor
    @ObservationIgnored private let engine = TriggerEngine()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let log = Logger(subsystem: Log.subsystem, category: "app")

    private enum Keys {
        static let enabled = "enabled"
        static let disabledBlockTriggers = "disabledBlockTriggers"
    }

    init() {
        defaults.register(defaults: [Keys.enabled: true])
        isEnabled = defaults.bool(forKey: Keys.enabled)
        let disabled = Set((defaults.stringArray(forKey: Keys.disabledBlockTriggers) ?? []).compactMap(BlockTrigger.init(rawValue:)))
        enabledBlockTriggers = Set(BlockTrigger.allCases).subtracting(disabled)

        var startEngine: (@MainActor (Bool) -> Void)?
        permissions = PermissionMonitor { trusted in startEngine?(trusted) }

        engine.isEnabled = isEnabled
        engine.detector.enabled = enabledBlockTriggers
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

    func requestPermission() {
        Permissions.requestTrust()
        Permissions.openSystemSettings()
    }
}
