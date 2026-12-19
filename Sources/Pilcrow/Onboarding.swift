import AppKit
import Permissions
import SwiftUI

/// The welcome window: what pilcrow does, the one permission it needs (with live status),
/// and a cheat sheet. Shown on first launch and whenever the permission is missing at
/// launch; reopened from the menu.
@MainActor
final class OnboardingWindow {
    private var window: NSWindow?

    func show(model: AppModel) {
        if window == nil {
            let hosting = NSHostingController(rootView: OnboardingView(model: model) { [weak self] in self?.close() })
            let window = NSWindow(contentViewController: hosting)
            window.title = String(localized: "Welcome to pilcrow")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }
}

private struct OnboardingView: View {
    @Bindable var model: AppModel
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to pilcrow")
                        .font(.title2.bold())
                    Text("Type Markdown in Apple Notes and it turns into Notes formatting as you type.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: model.permissions.isTrusted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(model.permissions.isTrusted ? .green : .orange)
                            .font(.title3)
                        Text(model.permissions.isTrusted
                             ? LocalizedStringKey("Device Control is allowed")
                             : LocalizedStringKey("Device Control is needed"))
                            .font(.headline)
                    }
                    Text("pilcrow reads the text around the cursor in Notes and uses Notes' own Format menu, through macOS Accessibility. Allow pilcrow under System Settings › Privacy & Security › Device Control and Data Access.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("pilcrow never reads or changes the Notes database, sends nothing about you or your notes over the network and does not log note content. The only thing it downloads is the update feed from GitHub, once a day.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    if !model.permissions.isTrusted {
                        Button("Open System Settings…") { model.requestPermission() }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            GroupBox("At the start of a paragraph") {
                cheatSheet([
                    ("# ", String(localized: "Title")),
                    ("## ", String(localized: "Heading")),
                    ("### ", String(localized: "Subheading")),
                    ("> ", String(localized: "Block Quote")),
                    ("[ ] ", String(localized: "Checklist")),
                    ("``` ↩", String(localized: "Monostyled")),
                    ("--- ↩", String(localized: "Divider")),
                ])
            }

            GroupBox("Anywhere") {
                cheatSheet([
                    ("**text**", String(localized: "Bold")),
                    ("*text*  _text_", String(localized: "Italic")),
                    ("~~text~~ ␣", String(localized: "Strikethrough")),
                    ("/", String(localized: "Insert a template")),
                ])
            }

            HStack {
                Toggle("Launch at Login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                Spacer()
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear { model.refreshSystemState() }
    }

    private func cheatSheet(_ rows: [(String, String)]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
            ForEach(rows, id: \.0) { row in
                GridRow {
                    Text(row.0).font(.body.monospaced())
                    Text(row.1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
    }
}
