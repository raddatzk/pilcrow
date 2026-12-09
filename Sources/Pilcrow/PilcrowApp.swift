import MarkdownTriggerCore
import SwiftUI

@main
struct PilcrowApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: "paragraphsign")
                .accessibilityLabel("pilcrow")
        }
        .menuBarExtraStyle(.menu)
    }
}

/// The menu bar menu: global switch, triggers, templates, permission, login item, quit.
struct MenuContent: View {
    @Bindable var model: AppModel

    var body: some View {
        Toggle("Enabled", isOn: $model.isEnabled)
            .keyboardShortcut("e")

        Divider()

        Section("Block triggers") {
            ForEach(BlockTrigger.allCases, id: \.self) { trigger in
                Toggle(trigger.menuTitle, isOn: Binding(
                    get: { model.isEnabled(trigger) },
                    set: { model.setEnabled(trigger, $0) }
                ))
                .disabled(!model.isEnabled)
            }
        }

        Section("Inline triggers") {
            ForEach(InlineTrigger.allCases, id: \.self) { trigger in
                Toggle(trigger.menuTitle, isOn: Binding(
                    get: { model.isEnabled(trigger) },
                    set: { model.setEnabled(trigger, $0) }
                ))
                .disabled(!model.isEnabled)
            }
        }

        Section("Templates") {
            Toggle("/  Insert Template", isOn: $model.templatesEnabled)
                .disabled(!model.isEnabled)
            Button("Open Templates Folder…") { model.openTemplatesFolder() }
        }

        Divider()

        if model.permissions.isTrusted {
            Text("Device Control: allowed")
        } else {
            Button("Allow Device Control…") { model.requestPermission() }
        }
        Toggle("Launch at Login", isOn: Binding(
            get: { model.launchAtLogin },
            set: { model.setLaunchAtLogin($0) }
        ))
        Button("Welcome & Cheat Sheet…") { model.showWelcome() }

        Divider()

        Text(verbatim: "pilcrow \(model.version)")
        Button("Quit pilcrow") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
            .onAppear { model.refreshSystemState() }
    }
}

extension BlockTrigger {
    var menuTitle: String {
        switch self {
        case .title: "#  " + String(localized: "Title")
        case .heading: "##  " + String(localized: "Heading")
        case .subheading: "###  " + String(localized: "Subheading")
        case .blockQuote: ">  " + String(localized: "Block Quote")
        case .checklist: "[ ]  " + String(localized: "Checklist")
        case .codeBlock: "```  " + String(localized: "Monostyled")
        case .divider: "---  " + String(localized: "Divider")
        }
    }
}

extension InlineTrigger {
    var menuTitle: String {
        switch self {
        case .bold: "**text**  " + String(localized: "Bold")
        case .italic: "*text*  " + String(localized: "Italic")
        case .strikethrough: "~~text~~  " + String(localized: "Strikethrough")
        }
    }
}
