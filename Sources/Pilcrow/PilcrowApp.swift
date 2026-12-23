import AppKit

// A menu bar app without a Dock icon (LSUIElement in App/Info.plist).
@main
enum PilcrowApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-render"), CommandLine.arguments.count > index + 1 {
            RenderSelfTest.render(to: URL(filePath: CommandLine.arguments[index + 1]))
            NSApp.terminate(nil)
            return
        }
        #endif
        _ = Updater.shared // starts Sparkle's daily check
        let model = AppModel()
        let statusItem = StatusItemController(model: model)
        self.statusItem = statusItem
        NSApp.mainMenu = makeMainMenu(settings: statusItem)
        model.start()
    }

    /// Opening pilcrow again (Finder, Spotlight) shows its settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItem?.showSettings()
        return false
    }

    /// Never visible (no Dock icon), but it gives pilcrow's windows ⌘W, ⌘, and ⌘Q.
    private func makeMainMenu(settings: StatusItemController) -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            main.addItem(item)
        }
        let open = NSMenuItem(title: String(localized: "Settings…"), action: #selector(StatusItemController.showSettings), keyEquivalent: ",")
        open.target = settings
        submenu("pilcrow", [
            open,
            NSMenuItem(title: String(localized: "Quit pilcrow"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        submenu(String(localized: "Window"), [
            NSMenuItem(title: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
        ])
        return main
    }
}
