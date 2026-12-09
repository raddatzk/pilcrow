/// The text right before the caret, as read from the document.
public struct TypingContext: Equatable, Sendable {
    /// Document text ending exactly at the caret. The last character is the one just typed.
    public var textBeforeCaret: String
    /// UTF-16 offset of the first unit of `textBeforeCaret` in the document.
    /// `0` means the text starts at the beginning of the document.
    public var start: Int

    public init(textBeforeCaret: String, start: Int) {
        precondition(start >= 0)
        self.textBeforeCaret = textBeforeCaret
        self.start = start
    }

    /// UTF-16 offset of the caret in the document.
    public var caret: Int { start + textBeforeCaret.utf16Length }
}

enum Unit {
    static let space: UInt16 = 0x20
    static let tab: UInt16 = 0x09
    static let backslash: UInt16 = 0x5C
    static let backtick: UInt16 = 0x60

    /// `\n`, `\r` and U+2029 end a paragraph. U+2028 (Shift-Return, line separator) does not.
    static func isParagraphSeparator(_ u: UInt16) -> Bool {
        u == 0x0A || u == 0x0D || u == 0x2029
    }

    /// Space, tab, NBSP, line separator or a paragraph separator.
    static func isWhitespace(_ u: UInt16) -> Bool {
        u == space || u == tab || u == 0xA0 || u == 0x2028 || isParagraphSeparator(u)
    }

    /// ASCII letters/digits and any non-ASCII unit that is a letter (good enough to tell
    /// "inside a word" for delimiter rules; surrogate halves, i.e. emoji, are not).
    static func isWordCharacter(_ u: UInt16) -> Bool {
        if u < 0x80 {
            return (0x30...0x39).contains(u) || (0x41...0x5A).contains(u) || (0x61...0x7A).contains(u)
        }
        if (0xD800...0xDFFF).contains(u) { return false } // emoji etc. are not word characters
        guard let scalar = Unicode.Scalar(u) else { return false }
        return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }
}
