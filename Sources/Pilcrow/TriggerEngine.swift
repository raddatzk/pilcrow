import AppKit
import MarkdownTriggerCore
import NotesAX
import os

/// Watches Notes and turns block triggers into Notes formatting.
///
/// Flow per keystroke (all on the main thread):
/// 1. `NotesObserver` reports a text change in some element (3–6 times per keystroke).
/// 2. Only a note body in the frontmost Notes counts. Its character count and selection are
///    compared with the previous state to decide whether the user just *typed* at the caret
///    (see `typedLength`).
/// 3. Up to `BlockTriggerDetector.lookbehind` characters before the caret go to the detector.
/// 4. The action is applied through Notes' menu items (see `apply`).
@MainActor
final class TriggerEngine {
    var isEnabled = true
    var detector = BlockTriggerDetector()

    private var observer: NotesObserver?
    private var menu: NotesMenu?
    private var baseline: Baseline?
    private var workspaceTokens: [NSObjectProtocol] = []
    private let log = Logger(subsystem: Log.subsystem, category: "engine")

    /// Text state of the focused note body after the last processed change.
    private struct Baseline {
        let area: NoteTextArea
        let length: Int
        let selection: NSRange
        /// Last few UTF-16 units before a collapsed caret (to recognise Smart Dashes).
        let tail: [UInt16]
    }

    /// How many characters one change may insert and still count as typing.
    private static let maxCoalescedInsert = 4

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
            menu = NotesMenu(app: .application(pid: pid))
            log.info("attached to Notes pid \(pid, privacy: .public)")
            // Give a freshly launched Notes a moment to build its menus, then cache them.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.menu?.warmUp()
            }
        } catch {
            log.error("cannot observe Notes: \(String(describing: error), privacy: .public)")
        }
    }

    private func detach() {
        observer?.invalidate()
        observer = nil
        menu = nil
        baseline = nil
    }

    // MARK: Events

    private func handle(_ event: NotesObserver.Event) {
        switch event {
        case .focusChanged(let element):
            guard let area = NoteTextArea(element) else { return }
            baseline = read(area)
            // A note body has focus, so Notes' menus are populated: build the menu cache
            // before the first trigger needs it.
            menu?.warmUp()
        case .textChanged(let element):
            guard let area = NoteTextArea(element) else { return }
            textChanged(in: area)
        }
    }

    private func read(_ area: NoteTextArea, previous: Baseline? = nil) -> Baseline? {
        guard let length = try? area.characterCount(), let selection = try? area.selectedRange() else { return nil }
        // Most notifications repeat the state we already have: skip the extra read.
        if let previous, previous.area == area, previous.length == length, previous.selection == selection {
            return previous
        }
        var tail: [UInt16] = []
        if selection.length == 0 {
            let start = max(0, selection.location - 4)
            tail = Array(((try? area.string(in: NSRange(location: start, length: selection.location - start))) ?? "").utf16)
        }
        return Baseline(area: area, length: length, selection: selection, tail: tail)
    }

    private func textChanged(in area: NoteTextArea) {
        guard let current = read(area, previous: baseline) else { return }
        let previous = baseline
        baseline = current
        guard isEnabled, NotesApp.isFrontmost, let previous, previous.area == area,
              let typed = typedLength(from: previous, to: current),
              (area.markedRange()?.length ?? 0) == 0
        else { return }

        let caret = current.selection.location
        let start = max(0, caret - BlockTriggerDetector.lookbehind)
        guard let text = try? area.string(in: NSRange(location: start, length: caret - start)),
              let action = detector.detect(BlockContext(textBeforeCaret: text, start: start), insertedLength: typed)
        else { return }

        let units = Array(text.utf16)
        let offset = action.deleteRange.location - start
        let expected = String(decoding: units[offset..<(offset + action.deleteRange.length)], as: UTF16.self)
        apply(action, expected: expected, in: area)
        baseline = read(area)
    }

    /// How many characters the user just typed at the caret, or `nil` if the change was
    /// something else (paste, undo/redo, deletion, caret movement, change elsewhere).
    private func typedLength(from previous: Baseline, to current: Baseline) -> Int? {
        guard previous.selection.length == 0, current.selection.length == 0 else {
            // Undo/redo leave the restored text selected: never a trigger.
            return nil
        }
        let delta = current.length - previous.length
        guard current.selection.location == previous.selection.location + delta else { return nil }

        if (1...Self.maxCoalescedInsert).contains(delta) {
            // Typing; several characters if Notes coalesced fast keystrokes into one change.
            return delta
        }
        // Smart Dashes: with Return typed right after "---", the substitution to "—" and the
        // paragraph break arrive as one change with a net loss of characters. Recognised by
        // the previous text ending in "-" and the new text ending in a paragraph break; a
        // deletion (Backspace) cannot produce that combination.
        if (-3...0).contains(delta),
           previous.tail.last == 0x2D,
           let last = current.tail.last, last == 0x0A || last == 0x0D || last == 0x2029 {
            return 1
        }
        return nil
    }

    // MARK: Applying

    /// Menu commands that produce a style, pressed in order.
    ///
    /// Block quote is an attribute on top of the paragraph style in Notes 27. Applied to an
    /// empty paragraph it comes out in title-sized type (measured on Notes 4.13), so the
    /// paragraph is set back to body text afterwards; the quote stays.
    private func commands(for style: BlockStyle) -> [NotesCommand] {
        switch style {
        case .heading: [.heading]
        case .subheading: [.subheading]
        case .blockQuote: [.blockQuote, .body]
        case .checklist: [.checklist]
        case .monostyled: [.monostyled]
        case .divider: [.insertDivider]
        }
    }

    /// Deletes the Markdown characters, then applies the style through Notes' menu.
    ///
    /// - Single undo step: the edits happen back to back, so Notes groups them and one ⌘Z
    ///   restores the typed Markdown (block quote needs two, see `commands(for:)`).
    /// - Menu presses run asynchronously in Notes' main loop, in order, before the next
    ///   keystroke is handled. Nothing here depends on their effect, so there is no waiting.
    ///   (Verifying by polling the paragraph's formatting was tried: it cannot tell success
    ///   for subheadings, whose caret frame equals body text, and inside quotes, whose
    ///   attributed text AX does not return. False alarms did more harm than the check.)
    /// - Before anything changes, Notes must be frontmost and every menu item enabled, and
    ///   the Markdown characters must still be exactly as typed.
    /// - The user may keep typing meanwhile. Their keystrokes land at Notes' caret, so the
    ///   deletion re-reads the live caret and restores it instead of using earlier positions.
    ///
    /// `expected` is the text in `action.deleteRange` as read when the trigger was detected.
    private func apply(_ action: BlockAction, expected: String, in area: NoteTextArea) {
        guard let menu else { return }
        let commands = commands(for: action.style)
        let started = ContinuousClock.now
        let delete = NSRange(location: action.deleteRange.location, length: action.deleteRange.length)
        let trigger = action.trigger.rawValue

        if let unavailable = commands.first(where: { !menu.isEnabled($0) }) {
            log.error("\(trigger, privacy: .public): menu item \(unavailable.rawValue, privacy: .public) not available")
            return
        }
        do {
            guard try deleteIfUnchanged(delete, expected: expected, in: area) else {
                log.error("\(trigger, privacy: .public): text changed meanwhile, not converting")
                return
            }
            for command in commands { try menu.press(command) }
            log.debug("\(trigger, privacy: .public) applied in \(ContinuousClock.now - started, privacy: .public)")
        } catch {
            log.error("\(trigger, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            if case NotesAXError.invalidElement = error { attach() }
        }
    }

    /// Deletes `range` if it still contains `expected`, keeping the user's caret/selection
    /// where it is relative to the surrounding text. Returns `false` if the text changed.
    private func deleteIfUnchanged(_ range: NSRange, expected: String, in area: NoteTextArea) throws -> Bool {
        let live = try area.selectedRange()
        guard try area.string(in: range) == expected else { return false }
        try area.setSelectedRange(range)
        try area.replaceSelection(with: "")
        if live.location >= NSMaxRange(range) {
            try area.setSelectedRange(NSRange(location: live.location - range.length, length: live.length))
        }
        return true
    }
}

enum Log {
    static let subsystem = Bundle.main.bundleIdentifier ?? "me.raddatz.pilcrow"
}
