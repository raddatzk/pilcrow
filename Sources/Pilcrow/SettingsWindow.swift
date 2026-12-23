import AppKit
import MarkdownTriggerCore
import ServiceManagement
import SwiftUI

/// Owns the single Settings window. Changes apply at once and are saved.
@MainActor
final class SettingsWindowController {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show() {
        model.refreshSystemState()
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = String(localized: "pilcrow Settings")
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("Settings")
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralTab(model: model) }
            Tab("Triggers", systemImage: "number") { TriggersTab(model: model) }
            Tab("Templates", systemImage: "doc.text") { TemplatesTab(model: model) }
        }
        .frame(minWidth: 520, minHeight: 480)
        // Login item and permission also change in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshSystemState()
        }
    }
}

struct GeneralTab: View {
    let model: AppModel
    @Bindable private var updater = Updater.shared

    init(model: AppModel) { self.model = model }

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if model.loginItemNeedsApproval {
                    LabeledContent("Allow pilcrow under Login Items to finish.") {
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
            }
            updates
            Section {
                LabeledContent {
                    if model.permissions.isTrusted {
                        Text("Allowed").foregroundStyle(.secondary)
                    } else {
                        Button("Open System Settings…") { model.requestPermission() }
                    }
                } label: {
                    Label {
                        Text("Device Control")
                    } icon: {
                        Image(systemName: model.permissions.isTrusted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(model.permissions.isTrusted ? .green : .orange)
                    }
                }
            } header: {
                Text("Permission")
            } footer: {
                Text("pilcrow needs it to read the text around the cursor in Notes and to use Notes’ Format menu.")
            }
            Section("Help") {
                LabeledContent("Welcome & Cheat Sheet") {
                    Button("Show") { model.showWelcome() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var updates: some View {
        Section {
            Toggle("Check for updates every day", isOn: $updater.checksAutomatically)
                .disabled(!updater.isAvailable)
            LabeledContent {
                Button("Check Now") { updater.checkForUpdates() }
                    .disabled(!updater.isAvailable || !updater.canCheck)
            } label: {
                Text(verbatim: "pilcrow \(model.version)")
            }
        } header: {
            Text("Updates")
        } footer: {
            if !updater.isAvailable {
                Text("This build doesn’t update itself: it is a development build.")
            } else if let last = updater.lastCheck {
                Text("Last checked \(last.formatted(date: .abbreviated, time: .shortened)). Installed with Homebrew? Updates come here too; `brew upgrade` leaves pilcrow alone.")
            } else {
                Text("Installed with Homebrew? Updates come here too; `brew upgrade` leaves pilcrow alone.")
            }
        }
    }
}

struct TriggersTab: View {
    let model: AppModel

    var body: some View {
        Form {
            Section("At the start of a paragraph") {
                ForEach(BlockTrigger.allCases, id: \.self) { trigger in
                    row(trigger.syntax, trigger.title,
                        isOn: Binding(get: { model.isEnabled(trigger) }, set: { model.setEnabled(trigger, $0) }))
                }
            }
            Section("Anywhere") {
                ForEach(InlineTrigger.allCases, id: \.self) { trigger in
                    row(trigger.syntax, trigger.title,
                        isOn: Binding(get: { model.isEnabled(trigger) }, set: { model.setEnabled(trigger, $0) }))
                }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ syntax: String, _ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack {
                Text(verbatim: title)
                Spacer()
                Text(verbatim: syntax).font(.body.monospaced()).foregroundStyle(.secondary)
            }
        }
    }
}

struct TemplatesTab: View {
    @Bindable var model: AppModel
    @State private var names: [String] = []

    var body: some View {
        Form {
            Section {
                Toggle("Insert templates with /", isOn: $model.templatesEnabled)
            } footer: {
                Text("Type / at the start of a paragraph or after a space, choose a template with ↑ and ↓ and insert it with ↩.")
            }
            Section {
                if names.isEmpty { Text("No templates yet.").foregroundStyle(.secondary) }
                ForEach(names, id: \.self) { Label($0, systemImage: "doc.text") }
                Button("Open Templates Folder…") { model.openTemplatesFolder() }
            } header: {
                Text("Your templates")
            } footer: {
                Text("Each template is a Markdown file; its name is the name in the list.")
            }
            Section("Placeholders") {
                placeholder("{{date}}  {{time}}  {{datetime}}", "Date and time")
                placeholder("{{weekday}}", "Day of the week")
                placeholder("{{clipboard}}", "Text on the clipboard")
                placeholder("{{cursor}}", "Where the cursor goes")
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
        // Back from the Finder: the folder may have changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in load() }
    }

    private func load() { names = model.templateNames() }

    private func placeholder(_ text: String, _ meaning: LocalizedStringKey) -> some View {
        LabeledContent(meaning) {
            Text(verbatim: text).font(.body.monospaced()).textSelection(.enabled)
        }
    }
}
