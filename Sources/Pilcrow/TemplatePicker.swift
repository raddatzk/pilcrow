import AppKit
import Observation
import SwiftUI

/// What the picker shows.
@MainActor
@Observable
final class TemplatePickerModel {
    var names: [String] = []
    var selection = 0

    var selectedName: String? { names.indices.contains(selection) ? names[selection] : nil }

    func move(_ delta: Int) {
        guard !names.isEmpty else { return }
        selection = (selection + delta + names.count) % names.count
    }
}

/// A small list under the caret. It never takes keyboard focus: the user keeps typing in
/// Notes (the query is text after the `/`), and ↑ ↓ ↩ ⇥ esc are taken by the keystroke gate
/// while the picker is visible.
@MainActor
final class TemplatePicker {
    let model = TemplatePickerModel()
    private var panel: NSPanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Shows the picker below `anchor` (screen rectangle of the `/`, top-left origin as
    /// Accessibility reports it).
    func show(names: [String], below anchor: CGRect) {
        if model.names != names { model.selection = 0 }
        model.names = names
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let size = panel.contentView?.fittingSize ?? CGSize(width: 260, height: 120)
        panel.setContentSize(size)
        panel.setFrameOrigin(origin(for: size, below: anchor))
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 120),
                            styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: TemplatePickerView(model: model))
        return panel
    }

    /// Converts the AX rectangle (origin top-left of the primary screen) to an AppKit window
    /// origin, below the line, or above it if there is no room.
    private func origin(for size: CGSize, below anchor: CGRect) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let lineBottom = primaryHeight - anchor.maxY
        let lineTop = primaryHeight - anchor.minY
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: anchor.minX, y: lineTop)) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        var origin = CGPoint(x: anchor.minX - 8, y: lineBottom - size.height - 4)
        if origin.y < visible.minY { origin.y = lineTop + 4 }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        return origin
    }
}

private struct TemplatePickerView: View {
    let model: TemplatePickerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Templates")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 4)
            ForEach(Array(model.names.prefix(8).enumerated()), id: \.offset) { index, name in
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .foregroundStyle(index == model.selection ? Color.white : Color.primary)
                    .background(index == model.selection ? Color.accentColor : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5))
            }
            Text("↩ insert   esc close")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
        }
        .padding(4)
        .frame(width: 260)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
    }
}
