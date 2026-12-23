#if DEBUG
import AppKit
import SwiftUI

/// Draws the popover and the Settings tabs into PNG files, to look at them without the running app:
/// `build/pilcrow.app/Contents/MacOS/Pilcrow --selftest-render DIR [-AppleLanguages "(de)"]`.
/// The engine stays off and no setting is changed. Started with `open -n build/pilcrow.app --args …`
/// it has pilcrow's own Device Control grant, from a shell it has the terminal's.
@MainActor
enum RenderSelfTest {
    static func render(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel()
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            save(MenuBarView(model: model, openSettings: {}, openTemplates: {}), size: nil, dark: dark, to: folder.appending(path: "popover\(suffix).png"))
            let size = NSSize(width: 560, height: 680)
            save(GeneralTab(model: model), size: size, dark: dark, to: folder.appending(path: "general\(suffix).png"))
            save(TriggersTab(model: model), size: size, dark: dark, to: folder.appending(path: "triggers\(suffix).png"))
            save(TemplatesTab(model: model), size: size, dark: dark, to: folder.appending(path: "templates\(suffix).png"))
        }
        save(SettingsView(model: model), size: NSSize(width: 560, height: 560), dark: false, to: folder.appending(path: "settings.png"))
        model.pause(for: 3600) // not saved
        save(MenuBarView(model: model, openSettings: {}, openTemplates: {}), size: nil, dark: false, to: folder.appending(path: "popover-paused.png"))
    }

    private static func save(_ view: some View, size: NSSize?, dark: Bool, to url: URL) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size ?? host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        // On a screen (outside its visible area): controls such as the tab bar only lay out there.
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFrontRegardless()
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.windowBackgroundColor.setFill()
            host.bounds.fill()
            NSGraphicsContext.restoreGraphicsState()
            host.cacheDisplay(in: host.bounds, to: rep)
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
