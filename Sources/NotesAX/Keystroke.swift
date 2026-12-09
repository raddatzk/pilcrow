import Carbon.HIToolbox
import CoreGraphics

/// Synthetic keystrokes posted straight into the Notes process.
///
/// Events posted with `postToPid` skip the session event taps and land in Notes' event queue.
/// Notes handles them after menu actions pressed earlier through Accessibility, which run
/// asynchronously in its main loop (measured on Notes 4.13). That ordering lets a menu press
/// be followed by a key that depends on its result, without polling.
///
/// Needs the same Accessibility permission as everything else (it covers posting events).
@MainActor
public enum Keystroke {
    public static let rightArrow = CGKeyCode(kVK_RightArrow)

    /// Posts key down and key up for `keyCode` with exactly `flags`, regardless of which
    /// modifier keys the user is holding.
    public static func post(_ keyCode: CGKeyCode, flags: CGEventFlags = [], to pid: pid_t) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { continue }
            event.flags = flags
            event.postToPid(pid)
        }
    }

    /// Key code that types `character` (lowercase ASCII letter) in the current keyboard
    /// layout, e.g. "z" is 6 on QWERTY and 16 on QWERTZ. Falls back to the ANSI position for
    /// layouts without that letter (Cyrillic, Greek…), which is what macOS uses for shortcuts
    /// there.
    public static func keyCode(for character: Character) -> CGKeyCode? {
        let layout = currentLayoutID()
        if layout != cachedLayout {
            cachedLayout = layout
            cachedCodes = buildTable()
        }
        return cachedCodes[character] ?? ansiFallback[character]
    }

    // MARK: Layout table

    private static var cachedLayout: String?
    private static var cachedCodes: [Character: CGKeyCode] = [:]

    private static let ansiFallback: [Character: CGKeyCode] = [
        "b": CGKeyCode(kVK_ANSI_B), "i": CGKeyCode(kVK_ANSI_I), "z": CGKeyCode(kVK_ANSI_Z),
    ]

    private static func currentLayoutID() -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String
    }

    private static func buildTable() -> [Character: CGKeyCode] {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var table: [Character: CGKeyCode] = [:]
        data.withUnsafeBytes { buffer in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in 0..<128 {
                var deadKeys: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0,
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                            &deadKeys, chars.count, &length, &chars)
                guard status == noErr, length == 1,
                      let scalar = Unicode.Scalar(chars[0]) else { continue }
                let ch = Character(scalar)
                if table[ch] == nil { table[ch] = CGKeyCode(code) }
            }
        }
        return table
    }
}
