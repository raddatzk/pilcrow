import AppKit
import Observation
import SwiftUI

/// The menu bar item: a left click opens the popover, a right click (or ⌃-click) a plain menu.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let popover = NSPopover()
    private lazy var settingsWindow = SettingsWindowController(model: model)

    init(model: AppModel) {
        self.model = model
        super.init()
        menu.delegate = self
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        let content = NSHostingController(rootView: MenuBarView(model: model, openSettings: { [weak self] in
            self?.showSettings()
        }, openTemplates: { [weak self] in
            self?.popover.performClose(nil)
            self?.model.openTemplatesFolder()
        }))
        // The popover follows the content's height (it changes with the enabled triggers).
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        observe()
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else if popover.isShown {
            popover.performClose(nil)
        } else if let button = item.button {
            model.refreshSystemState()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    /// Greys the icon out while pilcrow is off or paused, and adds a dot while the permission is missing.
    private func observe() {
        withObservationTracking {
            item.button?.appearsDisabled = !model.isActive
            item.button?.image = Self.icon(withDot: !model.permissions.isTrusted)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private static func icon(withDot dot: Bool) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: "paragraphsign", accessibilityDescription: "pilcrow") else { return nil }
        guard dot else { return symbol }
        let size = NSSize(width: symbol.size.width + 6, height: symbol.size.height)
        let image = NSImage(size: size, flipped: false) { _ in
            symbol.draw(in: NSRect(origin: .zero, size: symbol.size))
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: size.width - 5, y: size.height - 5, width: 5, height: 5)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "pilcrow"
        return image
    }

    // MARK: Right-click menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refreshSystemState()
        menu.removeAllItems()
        menu.addItem(info(model.statusText))
        menu.addItem(.separator())
        if !model.permissions.isTrusted {
            menu.addItem(action(String(localized: "Allow Device Control…"), #selector(allow)))
        } else {
            let toggle = action(String(localized: "Enabled"), #selector(toggleEnabled))
            toggle.state = model.isEnabled ? .on : .off
            menu.addItem(toggle)
            if model.pausedUntil != nil {
                menu.addItem(action(String(localized: "Resume"), #selector(resume)))
            } else if model.isActive {
                menu.addItem(action(String(localized: "Pause for 1 Hour"), #selector(pauseOneHour)))
            }
        }
        menu.addItem(.separator())
        menu.addItem(action(String(localized: "Settings…"), #selector(showSettings), key: ","))
        menu.addItem(action(String(localized: "Welcome & Cheat Sheet…"), #selector(showWelcome)))
        menu.addItem(.separator())
        menu.addItem(info(String(localized: "Version \(model.version)")))
        let update = action(String(localized: "Check for Updates…"), #selector(checkForUpdates))
        // The menu enables items by their action: no action while Sparkle can't check.
        if !(Updater.shared.isAvailable && Updater.shared.canCheck) { update.action = nil }
        menu.addItem(update)
        menu.addItem(action(String(localized: "Quit pilcrow"), #selector(quit), key: "q"))
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc func showSettings() {
        popover.performClose(nil)
        settingsWindow.show()
    }

    @objc private func allow() { model.requestPermission() }
    @objc private func toggleEnabled() { model.isEnabled.toggle() }
    @objc private func pauseOneHour() { model.pause(for: 3600) }
    @objc private func resume() { model.resume() }
    @objc private func showWelcome() { model.showWelcome() }
    @objc private func checkForUpdates() { Updater.shared.checkForUpdates() }
    @objc private func quit() { NSApp.terminate(nil) }
}
