import AppKit
import MarkdownTriggerCore
import NotesAX
import os

/// Watches Notes and turns block and inline triggers into Notes formatting.
///
/// Flow per keystroke (all on the main thread):
/// 1. `NotesObserver` reports a text change in some element (3–6 times per keystroke).
/// 2. Only a note body in the frontmost Notes counts. Its character count and selection are
///    compared with the previous state to decide whether the user just *typed* at the caret
///    (see `typedLength`).
/// 3. Up to `InlineTriggerDetector.lookbehind` characters before the caret go to the block
///    detector, then to the inline detector.
/// 4. The action is applied through Notes' menu items (see `apply`). Meanwhile
///    `KeystrokeGate` holds back further keystrokes.
@MainActor
final class TriggerEngine {
    var isEnabled = true { didSet { updateGate() } }
    var detector = BlockTriggerDetector()
    var inlineDetector = InlineTriggerDetector()
    /// Slash command for templates.
    var templatesEnabled = true { didSet { if !templatesEnabled { closePicker() } } }
    let templates = TemplateLibrary()

    private var observer: NotesObserver?
    private var menu: NotesMenu?
    private var notesPID: pid_t?
    private let gate = KeystrokeGate()
    private let picker = TemplatePicker()
    /// The note and location of the `/` while the picker is open.
    private var pickerAnchor: (area: NoteTextArea, slash: Int)?
    private var baseline: Baseline?
    /// Start of typing that completed a trigger which could not be converted yet.
    private var deferredFrom: Int?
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
        gate.onPickerKey = { [weak self] key, code in self?.pickerKey(key, code: code) }
        AXElement.setGlobalMessagingTimeout(0.5)
        let center = NSWorkspace.shared.notificationCenter
        let activation = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateGate() }
        }
        workspaceTokens.append(activation)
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
        gate.remove()
    }

    /// The gate only runs while Notes is frontmost and conversions are on.
    private func updateGate() {
        let active = isEnabled && observer != nil && NotesApp.isFrontmost
        if !active { closePicker() }
        gate.setActive(active)
        if active { gate.setTracking(baseline != nil) }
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
            notesPID = pid
            log.info("attached to Notes pid \(pid, privacy: .public)")
            // Give a freshly launched Notes a moment to build its menus, then cache them.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.menu?.warmUp()
            }
        } catch {
            log.error("cannot observe Notes: \(String(describing: error), privacy: .public)")
        }
        updateGate()
    }

    private func detach() {
        observer?.invalidate()
        observer = nil
        menu = nil
        notesPID = nil
        baseline = nil
        closePicker()
        updateGate()
    }

    // MARK: Events

    private func handle(_ event: NotesObserver.Event) {
        switch event {
        case .focusChanged(let element):
            // Notes also reports focus changes for the same text view (e.g. when a window
            // appears in front of it); only a different element closes the picker.
            if pickerAnchor?.area != NoteTextArea(element) {
                log.debug("picker: focus moved")
                closePicker()
            }
            guard let area = NoteTextArea(element) else {
                gate.setTracking(false)
                return
            }
            baseline = read(area)
            gate.setTracking(isEnabled && baseline != nil)
            // A note body has focus, so Notes' menus are populated: build the menu cache
            // before the first trigger needs it.
            menu?.warmUp()
        case .textChanged(let element):
            guard let area = NoteTextArea(element) else { return }
            textChanged(in: area)
        }
    }

    private func read(_ area: NoteTextArea, previous: Baseline? = nil) -> Baseline? {
        // Length and selection are two AX calls, and Notes may handle a keystroke between
        // them. Read until the length is the same before and after the selection.
        var snapshot: (length: Int, selection: NSRange)?
        for _ in 0..<4 {
            guard let length = try? area.characterCount(), let selection = try? area.selectedRange(),
                  let check = try? area.characterCount() else { return nil }
            snapshot = (length, selection)
            if check == length { break }
        }
        guard let (length, selection) = snapshot else { return nil }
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
        guard let previous, previous.length != current.length || previous.selection != current.selection else { return }
        gate.setTracking(isEnabled)
        if pickerAnchor != nil { updatePicker(area: area, selection: current.selection) }
        // Keys the gate saw going to Notes allow a larger coalesced insertion.
        let typed = previous.area == area
            ? typedLength(from: previous, to: current, limit: max(Self.maxCoalescedInsert, gate.inFlight))
            : nil
        // Typing at the caret consumes keys in flight; anything else (deletion, paste, caret
        // movement) resynchronises the count.
        gate.handled(typed: typed)
        guard isEnabled, NotesApp.isFrontmost, let typed, (area.markedRange()?.length ?? 0) == 0 else {
            deferredFrom = nil
            return
        }

        let caret = current.selection.location
        if templatesEnabled, pickerAnchor == nil { openPickerIfSlash(in: area, caret: caret, typed: typed) }
        // A trigger found earlier but not converted (keys were in flight) is still in range.
        let insertStart = min(deferredFrom ?? caret, caret - typed)
        deferredFrom = nil
        convertIfTriggered(in: area, caret: caret, insertStart: insertStart)
    }

    /// Runs the detectors on the text typed between `insertStart` and `caret` and converts.
    /// If keys are on their way to Notes, the conversion is deferred (see `KeystrokeGate`):
    /// the next change, or a retry shortly after, picks it up again.
    private func convertIfTriggered(in area: NoteTextArea, caret: Int, insertStart: Int, depth: Int = 0) {
        let start = max(0, caret - max(BlockTriggerDetector.lookbehind, InlineTriggerDetector.lookbehind))
        guard let text = try? area.string(in: NSRange(location: start, length: caret - start)) else { return }
        let context = TypingContext(textBeforeCaret: text, start: start)
        let inserted = min(caret - max(insertStart, start), text.utf16Length)
        let units = Array(text.utf16)
        func substring(_ r: MarkdownTriggerCore.TextRange) -> String {
            String(decoding: units[(r.location - start)..<(r.upperBound - start)], as: UTF16.self)
        }

        let block = detector.detect(context, insertedLength: inserted)
        let inline = block == nil ? inlineDetector.detect(context, insertedLength: inserted) : nil
        guard block != nil || inline != nil else { return }

        // Keys already on their way to Notes would land in the middle of the edits.
        guard gate.beginConverting() else {
            deferredFrom = insertStart
            scheduleRetry()
            return
        }
        do {
            defer { gate.endConverting() }
            if let block {
                apply(block, expected: substring(block.deleteRange), in: area)
            } else if let inline {
                apply(inline, expected: substring(inline.fullRange), in: area)
            }
        }
        baseline = read(area)
        // Deferred typing can hold more than one trigger: the one nearest the caret went
        // first (so earlier offsets stay valid); look again for the rest.
        if depth < 8, let now = baseline, now.selection.length == 0, now.selection.location > insertStart {
            convertIfTriggered(in: area, caret: now.selection.location, insertStart: insertStart, depth: depth + 1)
        }
    }

    private var retryScheduled = false

    /// Retries a deferred conversion once typing pauses (no new change arrives meanwhile).
    private func scheduleRetry() {
        guard !retryScheduled else { return }
        retryScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(20))
            guard let self else { return }
            self.retryScheduled = false
            guard let from = self.deferredFrom, let base = self.baseline, self.isEnabled, NotesApp.isFrontmost,
                  let now = self.read(base.area, previous: base) else { return }
            // A newer change is on its way through the observer; it will retry itself.
            guard now.length == base.length, now.selection == base.selection, now.selection.length == 0 else { return }
            self.deferredFrom = nil
            self.convertIfTriggered(in: base.area, caret: base.selection.location, insertStart: from)
        }
    }

    /// How many characters the user just typed at the caret, or `nil` if the change was
    /// something else (paste, undo/redo, deletion, caret movement, change elsewhere).
    private func typedLength(from previous: Baseline, to current: Baseline, limit: Int) -> Int? {
        guard previous.selection.length == 0, current.selection.length == 0 else {
            // Undo/redo leave the restored text selected: never a trigger.
            return nil
        }
        let delta = current.length - previous.length
        guard current.selection.location == previous.selection.location + delta else { return nil }

        if (1...limit).contains(delta) {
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
        case .title: [.title]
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

    /// Converts `**text**` & co.: deletes both delimiters, formats the content through Notes'
    /// menu and puts the caret back where the user is typing.
    ///
    /// Order of events (Notes runs menu presses asynchronously, but before events posted to
    /// it afterwards, see `Keystroke`):
    /// 1. AX: delete the closing, then the opening delimiter; select the content.
    /// 2. Press Bold/Italic/Strikethrough, unless the content already has that format (e.g.
    ///    `**x**` in a heading: pressing would make it *not* bold).
    /// 3. Post → to Notes: collapses the selection at the end of the content once the press
    ///    has run. Wait until AX reports the collapsed selection.
    /// 4. If the user typed nothing after the closing delimiter, the caret is right after the
    ///    formatted content and Notes would continue in bold/italic: post ⌘B/⌘I to switch the
    ///    typing style back. Otherwise restore the caret behind the typed characters.
    ///    (Strikethrough always has a following character, see `InlineTrigger`.)
    ///
    /// One ⌘Z restores the typed Markdown. `expected` is the text in `action.fullRange` as
    /// read when the trigger was detected.
    private func apply(_ action: InlineAction, expected: String, in area: NoteTextArea) {
        guard let menu, let pid = notesPID else { return }
        let started = ContinuousClock.now
        let trigger = action.trigger.rawValue
        let (command, format, resetKey): (NotesCommand, CharacterFormats, Character?) = switch action.style {
        case .bold: (.bold, .bold, "b")
        case .italic: (.italic, .italic, "i")
        case .strikethrough: (.strikethrough, .strikethrough, nil)
        }
        guard menu.isEnabled(command) else {
            log.error("\(trigger, privacy: .public): menu item \(command.rawValue, privacy: .public) not available")
            return
        }
        let opening = NSRange(location: action.opening.location, length: action.opening.length)
        let closing = NSRange(location: action.closing.location, length: action.closing.length)
        let content = NSRange(location: action.contentAfterDeletion.location, length: action.contentAfterDeletion.length)
        let full = NSRange(location: action.fullRange.location, length: action.fullRange.length)

        do {
            let live = try area.selectedRange()
            guard live.length == 0, live.location >= closing.upperBound,
                  try area.string(in: full) == expected else {
                log.error("\(trigger, privacy: .public): text changed meanwhile, not converting")
                return
            }
            try area.setSelectedRange(closing)
            try area.replaceSelection(with: "")
            try area.setSelectedRange(opening)
            try area.replaceSelection(with: "")
            try area.setSelectedRange(content)

            let alreadyFormatted = area.characterFormats(in: content)?.contains(format) ?? false
            if !alreadyFormatted { try menu.press(command) }

            Keystroke.post(Keystroke.rightArrow, to: pid)
            if !waitUntil({ (try? area.selectedRange())?.length == 0 }) {
                log.error("\(trigger, privacy: .public): selection did not collapse")
            }

            let caret = live.location - closing.length - opening.length
            if caret != content.upperBound {
                try area.setSelectedRange(NSRange(location: caret, length: 0))
            } else if !alreadyFormatted, let resetKey, let code = Keystroke.keyCode(for: resetKey) {
                Keystroke.post(code, flags: .maskCommand, to: pid)
            }
            log.debug("\(trigger, privacy: .public) applied in \(ContinuousClock.now - started, privacy: .public)\(alreadyFormatted ? " (already formatted, delimiters removed)" : "", privacy: .public)")
        } catch {
            log.error("\(trigger, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            if case NotesAXError.invalidElement = error { attach() }
        }
    }

    /// Polls `condition` for up to `timeout` (the main thread blocks; the keystroke gate holds
    /// the user's keys meanwhile).
    private func waitUntil(timeout: Duration = .milliseconds(300), _ condition: () -> Bool) -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline { return false }
            usleep(300)
        }
        return true
    }

    // MARK: Template picker

    /// Opens the picker if the user just typed a `/` that starts a slash command.
    private func openPickerIfSlash(in area: NoteTextArea, caret: Int, typed: Int) {
        let start = max(0, caret - SlashCommand.maxQueryLength - 2)
        guard let text = try? area.string(in: NSRange(location: start, length: caret - start)),
              let slash = SlashCommand.detect(TypingContext(textBeforeCaret: text, start: start), insertedLength: typed)
        else { return }
        pickerAnchor = (area, slash)
        updatePicker(area: area, selection: NSRange(location: caret, length: 0))
    }

    /// Follows the query typed after the `/`; closes the picker when the caret leaves the
    /// query, the query becomes invalid (space, line break) or nothing matches.
    private func updatePicker(area: NoteTextArea, selection: NSRange) {
        guard let anchor = pickerAnchor, anchor.area == area, selection.length == 0,
              selection.location > anchor.slash,
              let text = try? area.string(in: NSRange(location: anchor.slash, length: selection.location - anchor.slash)),
              text.hasPrefix("/"),
              let query = SlashCommand.query(fromTextAfterSlash: String(text.dropFirst()))
        else {
            log.debug("picker: query invalid (sel \(selection.location, privacy: .public),\(selection.length, privacy: .public) slash \(self.pickerAnchor?.slash ?? -1, privacy: .public))")
            return closePicker()
        }
        let names = Array(TemplateMatcher.rank(templates.templates().map(\.name), query: query).prefix(8))
        guard !names.isEmpty, let rect = area.bounds(for: NSRange(location: anchor.slash, length: 1)) else {
            log.debug("picker: no match or no bounds")
            return closePicker()
        }
        picker.show(names: names, below: rect)
        gate.setIntercepting(true)
        log.debug("picker shows \(names.count, privacy: .public) templates")
    }

    private func closePicker() {
        guard pickerAnchor != nil || picker.isVisible else { return }
        log.debug("picker closed")
        pickerAnchor = nil
        picker.hide()
        gate.setIntercepting(false)
    }

    /// A key the gate took while the picker was visible.
    private func pickerKey(_ key: KeystrokeGate.PickerKey, code: CGKeyCode) {
        log.debug("picker key \(String(describing: key), privacy: .public), open: \(self.pickerAnchor != nil, privacy: .public)")
        guard pickerAnchor != nil else {
            // The picker closed while the key was on its way: give it to Notes after all.
            if let pid = notesPID { Keystroke.post(code, to: pid) }
            return
        }
        switch key {
        case .up: picker.model.move(-1)
        case .down: picker.model.move(1)
        case .cancel: closePicker()
        case .accept: insertSelectedTemplate()
        }
    }

    /// Replaces `/query` with the selected template, through Notes' "Paste as Markdown".
    ///
    /// 1. Render placeholders; `{{cursor}}` becomes a private-use marker character.
    /// 2. Select `/query`.
    /// 3. Put the Markdown on the pasteboard (saving everything on it first, see
    ///    `PasteboardSwap`), press Edit › Paste as Markdown, which replaces the selection,
    ///    wait until the text changed (~10 ms), restore the pasteboard.
    /// 4. Find the marker in the inserted text, delete it and leave the caret there.
    /// Keys typed meanwhile are held by the gate.
    private func insertSelectedTemplate() {
        guard let anchor = pickerAnchor, let name = picker.model.selectedName, let menu else { return }
        closePicker()
        guard let template = templates.templates().first(where: { $0.name == name }),
              let source = templates.content(of: template) else { return }
        guard menu.isEnabled(.pasteAsMarkdown) else {
            log.error("template: Paste as Markdown not available")
            return
        }
        let markdown = TemplateRenderer(clipboard: NSPasteboard.general.string(forType: .string)).render(source)
        guard !markdown.isEmpty else { return }
        let started = ContinuousClock.now
        let area = anchor.area

        _ = gate.beginConverting(force: true)
        defer {
            gate.endConverting()
            baseline = read(area)
        }
        do {
            let live = try area.selectedRange()
            guard live.length == 0, live.location > anchor.slash else { return }
            let range = NSRange(location: anchor.slash, length: live.location - anchor.slash)
            let typed = try area.string(in: range)
            guard typed.hasPrefix("/"), SlashCommand.query(fromTextAfterSlash: String(typed.dropFirst())) != nil else { return }
            // Paste over the selected `/query`: replacing and inserting are one undo step.
            try area.setSelectedRange(range)
            let before = try area.characterCount() - range.length
            let landed = try PasteboardSwap.withMarkdown(markdown) {
                try menu.press(.pasteAsMarkdown)
                return waitUntil(timeout: .milliseconds(500)) {
                    ((try? area.selectedRange())?.length ?? 1) == 0
                        && ((try? area.characterCount()) ?? 0) != before + range.length
                }
            }
            guard landed else {
                try? area.setSelectedRange(NSRange(location: live.location, length: 0))
                log.error("template: paste did not land")
                return
            }

            let marker = String(TemplateRenderer.cursorMarker)
            if markdown.contains(marker) {
                let inserted = NSRange(location: anchor.slash, length: max(0, try area.characterCount() - before))
                let text = try area.string(in: inserted) as NSString
                let found = text.range(of: marker)
                if found.location != NSNotFound {
                    try area.setSelectedRange(NSRange(location: anchor.slash + found.location, length: found.length))
                    try area.replaceSelection(with: "")
                }
            }
            log.debug("template inserted in \(ContinuousClock.now - started, privacy: .public)")
        } catch {
            log.error("template failed: \(String(describing: error), privacy: .public)")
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
