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
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Menu: global switch, block and inline triggers, templates, permission status, quit.
/// Onboarding, settings window and login item follow in a later phase.
struct MenuContent: View {
    @Bindable var model: AppModel

    var body: some View {
        Toggle("Enabled", isOn: $model.isEnabled)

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
            Toggle("/  Insert template", isOn: $model.templatesEnabled)
                .disabled(!model.isEnabled)
            Button("Open Templates Folder…") { model.openTemplatesFolder() }
        }

        Divider()

        if model.permissions.isTrusted {
            Text("Device Control: allowed")
        } else {
            Button("Allow Device Control…") { model.requestPermission() }
        }

        Divider()

        Button("Quit pilcrow") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

extension BlockTrigger {
    var menuTitle: String {
        switch self {
        case .heading: "#  Heading"
        case .subheading: "## / ###  Subheading"
        case .blockQuote: ">  Block Quote"
        case .checklist: "[ ]  Checklist"
        case .codeBlock: "```  Monostyled"
        case .divider: "---  Divider"
        }
    }
}

extension InlineTrigger {
    var menuTitle: String {
        switch self {
        case .bold: "**text**  Bold"
        case .italic: "*text*  Italic"
        case .strikethrough: "~~text~~  Strikethrough"
        }
    }
}
