import CoreGraphics
import Foundation
import os

/// Keeps the user's keystrokes from reaching Notes in the middle of a conversion.
///
/// An active event tap on its own thread sees every key event before Notes does:
/// - It counts text keys passed on to Notes whose change the engine has not seen yet
///   ("in flight"). AX reports a change only after Notes has handled a key, so a fast
///   typist's next keys can already be on their way. The engine converts only when nothing
///   is in flight (`beginConverting`), otherwise it waits for the next change, which then
///   includes those keys.
/// - While a conversion runs, it holds further key events (blocking the tap holds the whole
///   event stream, so they stay in order) and lets them go when the conversion is done.
///
/// Measured on macOS 27.2: while the tap blocks on one event, the window server does not
/// deliver the events before it to Notes either. So the gate cannot wait for Notes to catch
/// up; it can only keep new keys out while pilcrow edits.
///
/// The tap runs off the main thread so holding keys never blocks the engine, and Notes
/// (which may need pilcrow's main thread while handling a menu shortcut, pilcrow being in the
/// menu bar) is never kept waiting by it. Enabled only while Notes is frontmost.
final class KeystrokeGate: @unchecked Sendable {
    /// Shared between the tap thread and the main thread, protected by `condition`.
    private let condition = NSCondition()
    /// Count keys only while a note body has focus and conversions are on.
    private var tracking = false
    /// When each text key passed to Notes whose change the engine has not handled yet went
    /// through, oldest first.
    private var passes: [Date] = []
    /// A conversion is running on the main thread.
    private var converting = false
    /// The template picker is visible: ↑ ↓ ↩ ⇥ esc go to it instead of Notes.
    private var intercepting = false
    /// Key codes whose key down was taken, so their key up is taken too.
    private var takenKeys: Set<Int64> = []

    /// Keys the picker uses.
    enum PickerKey: Sendable { case up, down, accept, cancel }
    /// Called on the main thread for a key taken while intercepting.
    nonisolated(unsafe) var onPickerKey: (@MainActor (PickerKey, CGKeyCode) -> Void)?

    private static let pickerKeys: [Int64: PickerKey] = [
        126: .up, 125: .down, 36: .accept, 76: .accept, 48: .accept, 53: .cancel,
    ]

    /// Longest time a key is held (a conversion takes 5–50 ms).
    private static let maxHold: TimeInterval = 0.25
    /// Keys still in flight after this long are dropped: Notes handles a key within ~15 ms (up to ~100 ms when keys pile up),
    /// so such a key typed nothing (dead key, a key Notes swallowed) or its change was
    /// merged with another one. Without this the count would drift.
    private static let staleAfter: TimeInterval = 0.15

    private var tap: CFMachPort?
    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private let log = Logger(subsystem: Log.subsystem, category: "gate")

    // MARK: Main-thread interface

    /// Turns the tap on or off (installs it on first use).
    @MainActor func setActive(_ active: Bool) {
        if active && tap == nil { install() }
        if let tap { CGEvent.tapEnable(tap: tap, enable: active) }
        if !active { update { $0.tracking = false } }
    }

    @MainActor func remove() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let runLoop { CFRunLoopStop(runLoop) }
        tap = nil
        runLoop = nil
        thread = nil
    }

    /// Whether keys are counted (a note body has focus and conversions are on).
    func setTracking(_ on: Bool) { update { $0.tracking = on } }

    /// Keys currently in flight; the engine uses it to accept larger coalesced insertions.
    var inFlight: Int { condition.lock(); defer { condition.unlock() }; pruneStale(); return passes.count }

    /// The engine handled a change: `typed` characters were typed at the caret (`nil`: the
    /// change was something else, resynchronise).
    func handled(typed: Int?) {
        update { s in
            if let typed { s.passes.removeFirst(min(typed, s.passes.count)) } else { s.passes.removeAll() }
        }
    }

    /// Starts a conversion if no key is in flight; from then on keys are held until
    /// `endConverting`. Returns `false` if keys are in flight (convert later), unless `force`.
    func beginConverting(force: Bool = false) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        pruneStale()
        guard passes.isEmpty || force else { return false }
        converting = true
        return true
    }

    func endConverting() { update { $0.converting = false } }

    /// While on, the picker keys are taken from the event stream and reported via `onPickerKey`.
    func setIntercepting(_ on: Bool) { update { $0.intercepting = on } }

    /// Call with `condition` locked.
    private func pruneStale() {
        let limit = Date(timeIntervalSinceNow: -Self.staleAfter)
        passes.removeAll { $0 < limit }
    }

    private func update(_ change: (KeystrokeGate) -> Void) {
        condition.lock()
        change(self)
        condition.broadcast()
        condition.unlock()
    }

    // MARK: Tap thread

    /// Whether the picker takes this key event (key down or up). Runs on the tap thread.
    private func takes(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        condition.lock()
        defer { condition.unlock() }
        if type == .keyUp { return takenKeys.remove(code) != nil }
        guard intercepting, let key = Self.pickerKeys[code],
              event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty
        else { return false }
        takenKeys.insert(code)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onPickerKey?(key, CGKeyCode(code)) }
        }
        return true
    }

    /// Runs on the tap thread for every key down before it goes on.
    private func keyDown(_ event: CGEvent) {
        let kind = Self.textKind(of: event)
        condition.lock()
        defer { condition.unlock() }
        if converting {
            let start = Date()
            let deadline = start.addingTimeInterval(Self.maxHold)
            while converting {
                if !condition.wait(until: deadline) {
                    log.error("conversion took too long, letting keys through")
                    converting = false
                }
            }
            log.debug("held key \(Int(Date().timeIntervalSince(start) * 1000), privacy: .public) ms")
        }
        guard tracking, kind != nil else { return }
        passes.append(Date())
    }

    enum TextKind { case letterOrDigit, other }

    /// What a key press types: `nil` for keys that type nothing at the caret (shortcuts,
    /// arrows, Delete, Tab, Escape).
    static func textKind(of event: CGEvent) -> TextKind? {
        if !event.flags.intersection([.maskCommand, .maskControl]).isEmpty { return nil }
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length, unicodeString: &chars)
        guard length > 0 else { return nil }
        let u = chars[0]
        if u == 0x0D || u == 0x03 { return .other } // Return, Enter
        if u < 0x20 || u == 0x7F || (0xF700...0xF8FF).contains(u) { return nil }
        if let scalar = Unicode.Scalar(u), scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
            return .letterOrDigit
        }
        return .other
    }

    @MainActor private func install() {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                let gate = Unmanaged<KeystrokeGate>.fromOpaque(refcon).takeUnretainedValue()
                switch type {
                case .tapDisabledByTimeout, .tapDisabledByUserInput:
                    gate.reenable()
                case .keyDown:
                    if gate.takes(type, event) { return nil }
                    gate.keyDown(event)
                case .keyUp:
                    if gate.takes(type, event) { return nil }
                default:
                    break
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            log.error("cannot create event tap")
            return
        }
        tap = port
        nonisolated(unsafe) let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var loop: CFRunLoop?
        let thread = Thread {
            loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, source, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "pilcrow.keystroke-gate"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        runLoop = loop
        self.thread = thread
        log.info("keystroke gate installed")
    }

    private func reenable() {
        log.error("event tap was disabled by the system, re-enabling")
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }
}
