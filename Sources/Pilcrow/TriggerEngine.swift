import AppKit
import MarkdownTriggerCore
import NotesAX
import os

/// Watches Notes and turns block triggers into Notes formatting.
///
/// Flow per keystroke (all on the main thread):
/// 1. `NotesObserver` reports a text change in some element.
/// 2. Only a note body in the frontmost Notes counts. Its character count and selection are
///    compared with the previous state: a trigger is considered only if exactly one
///    character was inserted at the caret (typing, not paste, undo or autocorrect).
/// 3. Up to `BlockTriggerDetector.lookbehind` characters before the caret go to the detector.
/// 4. The action is applied through Notes' menu items (see `apply`).
@MainActor
final class TriggerEngine {
    var isEnabled = true
    var detector = BlockTriggerDetector()

    private var observer: NotesObserver?
    private var menu: NotesMenu?
    private var app: AXElement?
    private var baseline: Baseline?
    private var workspaceTokens: [NSObjectProtocol] = []
    private let log = Logger(subsystem: Log.subsystem, category: "engine")

    /// Text state of the focused note body after the last processed change.
    private struct Baseline {
        let area: NoteTextArea
        let length: Int
        let selection: NSRange
    }

    // MARK: Lifecycle

    func start() {
        guard workspaceTokens.isEmpty else { return }
        AXElement.setGlobalMessagingTimeout(0.5)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == NotesApp.bundleIdentifier else { return }
                MainActor.assumeIsolated { self?.attach() }
            }
            workspaceTokens.append(token)
        }
        attach()
    }

    func stop() {
        workspaceTokens.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceTokens = []
        detach()
    }

    /// (Re)connects to the running Notes process, or disconnects if there is none.
    private func attach() {
        detach()
        guard let notes = NotesApp.running else {
            log.info("Notes not running")
            return
        }
        let pid = notes.processIdentifier
        do {
            observer = try NotesObserver(pid: pid) { [weak self] event in self?.handle(event) }
            let appElement = AXElement.application(pid: pid)
            app = appElement
            menu = NotesMenu(app: appElement)
            log.info("attached to Notes pid \(pid, privacy: .public)")
        } catch {
            log.error("cannot observe Notes: \(String(describing: error), privacy: .public)")
        }
    }

    private func detach() {
        observer?.invalidate()
        observer = nil
        menu = nil
        app = nil
        baseline = nil
    }

    // MARK: Events

    private func handle(_ event: NotesObserver.Event) {
        switch event {
        case .focusChanged(let element):
            baseline = NoteTextArea(element).flatMap(readBaseline)
        case .textChanged(let element):
            guard let area = NoteTextArea(element) else { return }
            textChanged(in: area)
        }
    }

    private func readBaseline(_ area: NoteTextArea) -> Baseline? {
        guard let length = try? area.characterCount(), let selection = try? area.selectedRange() else { return nil }
        return Baseline(area: area, length: length, selection: selection)
    }

    private func textChanged(in area: NoteTextArea) {
        guard let current = readBaseline(area) else { return }
        let previous = baseline
        baseline = current

        guard isEnabled, NotesApp.isFrontmost,
              let previous, previous.area == area,
              // Exactly one character typed at a collapsed caret.
              previous.selection.length == 0, current.selection.length == 0,
              current.length == previous.length + 1,
              current.selection.location == previous.selection.location + 1,
              (area.markedRange()?.length ?? 0) == 0
        else { return }

        let caret = current.selection.location
        let start = max(0, caret - BlockTriggerDetector.lookbehind)
        guard let text = try? area.string(in: NSRange(location: start, length: caret - start)),
              let action = detector.detect(BlockContext(textBeforeCaret: text, start: start))
        else { return }

        apply(action, in: area)
        baseline = readBaseline(area)
    }

    // MARK: Applying

    private func command(for style: BlockStyle) -> NotesCommand {
        switch style {
        case .heading: .heading
        case .subheading: .subheading
        case .blockQuote: .blockQuote
        case .checklist: .checklist
        case .monostyled: .monostyled
        case .divider: .insertDivider
        }
    }

    /// Applies an action so that Notes records it as a single undo step:
    /// all edits happen back to back without sleeping, and completion of the asynchronous
    /// menu action is detected by polling the paragraph's formatting.
    private func apply(_ action: BlockAction, in area: NoteTextArea) {
        guard let menu else { return }
        let command = command(for: action.style)
        let started = ContinuousClock.now
        let delete = NSRange(location: action.deleteRange.location, length: action.deleteRange.length)
        let trigger = action.trigger.rawValue

        guard menu.isEnabled(command) else {
            log.error("\(trigger, privacy: .public): menu item \(command.rawValue, privacy: .public) not available")
            return
        }

        do {
            switch action.order {
            case .styleThenDelete:
                // Verify the style landed before deleting anything: if it doesn't, the
                // user's text stays exactly as typed.
                let before = area.styleSignature(at: delete.location, length: delete.length)
                try menu.press(command)
                guard waitUntil({ area.styleSignature(at: delete.location, length: delete.length) != before }) else {
                    log.error("\(trigger, privacy: .public): style did not apply, leaving text unchanged")
                    return
                }
                try area.setSelectedRange(delete)
                try area.replaceSelection(with: "")

            case .deleteThenStyle:
                let removed = try area.string(in: delete)
                try area.setSelectedRange(delete)
                try area.replaceSelection(with: "")
                let before = area.styleSignature(at: delete.location, length: 1)
                try menu.press(command)
                guard waitUntil({ area.styleSignature(at: delete.location, length: 1) != before }) else {
                    // Put the typed characters back so nothing is lost.
                    try area.setSelectedRange(NSRange(location: delete.location, length: 0))
                    try area.replaceSelection(with: removed)
                    log.error("\(trigger, privacy: .public): style did not apply, restored text")
                    return
                }
            }
            log.debug("\(trigger, privacy: .public) applied in \(ContinuousClock.now - started, privacy: .public)")
        } catch {
            log.error("\(trigger, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            if case NotesAXError.invalidElement = error { attach() }
        }
    }

    /// Polls `condition` for up to `timeout`. Blocks the main thread briefly (the menu action
    /// typically lands after 2–5 ms); keystrokes and AX notifications queue up meanwhile.
    private func waitUntil(timeout: Duration = .milliseconds(300), _ condition: () -> Bool) -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            usleep(500)
        }
        return condition()
    }
}

enum Log {
    static let subsystem = Bundle.main.bundleIdentifier ?? "me.raddatz.pilcrow"
}
