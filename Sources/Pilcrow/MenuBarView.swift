import MarkdownTriggerCore
import SwiftUI

/// The menu bar popover: on/off, what can be typed right now, pause and the templates folder.
/// Single triggers are switched in Settings. A right click on the icon opens a plain menu.
struct MenuBarView: View {
    @Bindable var model: AppModel
    let openSettings: () -> Void
    let openTemplates: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MenuBarMetrics.spacing) {
            MenuBarHeader(name: "pilcrow", status: model.statusText, isOn: model.isActive) {
                Image(systemName: "paragraphsign").font(.title2)
            } control: {
                if model.permissions.isTrusted {
                    Toggle("Enabled", isOn: $model.isEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                } else {
                    Button("Allow…") { model.requestPermission() }
                }
            }

            MenuBarCard { cheatSheet }
                .opacity(model.isActive ? 1 : 0.45)

            HStack(spacing: 8) {
                pauseTile
                MenuBarTile(title: String(localized: "Templates"), symbol: "folder", action: openTemplates)
                    .help("Open the templates folder")
            }

            MenuBarFooter(settingsLabel: String(localized: "Settings"), quitLabel: String(localized: "Quit pilcrow"),
                          openSettings: openSettings) { EmptyView() }
        }
        .padding(MenuBarMetrics.padding)
        .frame(width: MenuBarMetrics.contentWidth + 2 * MenuBarMetrics.padding)
    }

    /// The triggers that are switched on.
    @ViewBuilder private var cheatSheet: some View {
        let block = BlockTrigger.allCases.filter(model.isEnabled)
        let inline = InlineTrigger.allCases.filter(model.isEnabled)
        if block.isEmpty, inline.isEmpty, !model.templatesEnabled {
            Text("All triggers are off. Switch them on in Settings.")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(block, id: \.self) { row($0.syntax, $0.title) }
                ForEach(inline, id: \.self) { row($0.syntax, $0.title) }
                if model.templatesEnabled { row("/", String(localized: "Insert a template")) }
            }
        }
    }

    private func row(_ syntax: String, _ title: String) -> some View {
        GridRow {
            Text(verbatim: syntax).font(.callout.monospaced())
            Text(verbatim: title).font(.callout).foregroundStyle(.secondary)
        }
    }

    /// A click pauses for an hour or resumes; the context menu has other durations.
    private var pauseTile: some View {
        let paused = model.pausedUntil != nil
        return MenuBarTile(title: paused ? String(localized: "Resume") : String(localized: "Pause 1 h"),
                           symbol: paused ? "play.fill" : "pause.fill", active: paused) {
            paused ? model.resume() : model.pause(for: 3600)
        }
        .disabled(!paused && !model.isActive)
        .contextMenu {
            Button("Pause for 15 Minutes") { model.pause(for: 15 * 60) }
            Button("Pause for 1 Hour") { model.pause(for: 3600) }
            Button("Pause Until Tomorrow") { model.pauseUntilTomorrow() }
        }
        .help("Pause for an hour; right-click for other durations")
    }
}

/// How a trigger is typed and what it makes, for the popover, Settings and the welcome window.
extension BlockTrigger {
    var syntax: String {
        switch self {
        case .title: "#"
        case .heading: "##"
        case .subheading: "###"
        case .blockQuote: ">"
        case .checklist: "[ ]"
        case .codeBlock: "``` ↩"
        case .divider: "--- ↩"
        }
    }

    var title: String {
        switch self {
        case .title: String(localized: "Title")
        case .heading: String(localized: "Heading")
        case .subheading: String(localized: "Subheading")
        case .blockQuote: String(localized: "Block Quote")
        case .checklist: String(localized: "Checklist")
        case .codeBlock: String(localized: "Monostyled")
        case .divider: String(localized: "Divider")
        }
    }
}

extension InlineTrigger {
    var syntax: String {
        switch self {
        case .bold: "**text**"
        case .italic: "*text*"
        case .strikethrough: "~~text~~ ␣"
        }
    }

    var title: String {
        switch self {
        case .bold: String(localized: "Bold")
        case .italic: String(localized: "Italic")
        case .strikethrough: String(localized: "Strikethrough")
        }
    }
}
