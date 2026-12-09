/// Inline Markdown triggers: a delimiter pair around text within one paragraph.
public enum InlineTrigger: String, CaseIterable, Codable, Sendable {
    /// `**text**` or `__text__`
    case bold
    /// `*text*` or `_text_`
    case italic
    /// `~~text~~`, completed by the character typed after the closing `~~`
    case strikethrough

    public var style: InlineStyle {
        switch self {
        case .bold: .bold
        case .italic: .italic
        case .strikethrough: .strikethrough
        }
    }

    /// Delimiters for this trigger, longest first.
    var delimiters: [[UInt16]] {
        switch self {
        case .bold: [Array("**".utf16), Array("__".utf16)]
        case .italic: [Array("*".utf16), Array("_".utf16)]
        case .strikethrough: [Array("~~".utf16)]
        }
    }

    /// Whether the trigger fires as soon as the closing delimiter is typed, or only once a
    /// following whitespace or punctuation character is typed.
    ///
    /// Strikethrough waits for the next character because Notes keeps strikethrough as the
    /// typing style after the converted run, and there is no way to switch it off from
    /// outside (no shortcut, and pressing the menu item at the caret has no effect; measured
    /// on Notes 4.13). Once the next character exists, typing continues with its style.
    public var firesOnClosingDelimiter: Bool { self != .strikethrough }
}

/// Character formats in Notes that inline triggers map to.
public enum InlineStyle: String, CaseIterable, Sendable {
    case bold, italic, strikethrough
}

/// A delimiter pair around non-empty text, as absolute UTF-16 ranges in the document.
///
/// The caller deletes `closing`, then `opening` (closing first keeps `opening` valid), and
/// formats the content, which then starts at `opening.location`.
public struct InlineAction: Equatable, Sendable {
    public var trigger: InlineTrigger
    public var opening: TextRange
    public var content: TextRange
    public var closing: TextRange

    public var style: InlineStyle { trigger.style }

    /// Range covering both delimiters and the content.
    public var fullRange: TextRange {
        TextRange(location: opening.location, length: closing.upperBound - opening.location)
    }

    /// Where the content is once both delimiters are deleted.
    public var contentAfterDeletion: TextRange {
        TextRange(location: opening.location, length: content.length)
    }

    public init(trigger: InlineTrigger, opening: TextRange, content: TextRange, closing: TextRange) {
        self.trigger = trigger
        self.opening = opening
        self.content = content
        self.closing = closing
    }
}

/// Decides whether the text just typed completes an inline trigger.
///
/// Rules (a conservative subset of CommonMark emphasis, tuned for typing):
/// - Opening and closing delimiter are in the same paragraph, and the content between them
///   is non-empty, does not start or end with whitespace and does not contain the delimiter.
/// - Delimiter runs must have exactly the delimiter's length: `***x***` and `**x*` do nothing.
/// - The opening delimiter is not preceded by a letter or digit (so `snake_case_name`,
///   `2*3*4` and intraword emphasis stay text) and not by a backslash (escape).
/// - The content does not end with a backslash (escaped closing delimiter).
/// - Strikethrough: the character after the closing `~~` must be whitespace, a paragraph
///   break or punctuation (see `InlineTrigger.firesOnClosingDelimiter`).
public struct InlineTriggerDetector: Sendable {
    /// How many UTF-16 units before the caret callers should pass in `TypingContext`.
    public static let lookbehind = 512

    public var enabled: Set<InlineTrigger>

    public init(enabled: Set<InlineTrigger> = Set(InlineTrigger.allCases)) {
        self.enabled = enabled
    }

    /// Detects a trigger completed by the last `insertedLength` UTF-16 units (fast typing can
    /// coalesce several keystrokes into one change). The completing character must be among
    /// them; characters typed after it are left alone.
    public func detect(_ context: TypingContext, insertedLength: Int = 1) -> InlineAction? {
        guard !enabled.isEmpty, insertedLength > 0 else { return nil }
        let u = Array(context.textBeforeCaret.utf16)
        let firstInserted = max(0, u.count - insertedLength)
        // Lower bound for the opening delimiter: the start of the paragraph that was being
        // typed in. Separators among the inserted units are handled by `match`, which never
        // looks across a paragraph break.
        var paragraphStart = 0
        for i in stride(from: firstInserted - 1, through: 0, by: -1) where Unit.isParagraphSeparator(u[i]) {
            paragraphStart = i + 1
            break
        }

        // Cut points: `end` is the index right after the completing character.
        for end in stride(from: u.count, to: firstInserted, by: -1) {
            for trigger in InlineTrigger.allCases where enabled.contains(trigger) {
                let closingEnd = trigger.firesOnClosingDelimiter ? end : end - 1
                if !trigger.firesOnClosingDelimiter {
                    guard closingEnd > 0, isClosingFollower(u[closingEnd]) else { continue }
                }
                for d in trigger.delimiters {
                    if let open = match(d, closingEnd: closingEnd, in: u, paragraphStart: paragraphStart) {
                        return InlineAction(
                            trigger: trigger,
                            opening: TextRange(location: context.start + open, length: d.count),
                            content: TextRange(location: context.start + open + d.count,
                                               length: closingEnd - d.count - open - d.count),
                            closing: TextRange(location: context.start + closingEnd - d.count, length: d.count))
                    }
                }
            }
        }
        return nil
    }

    /// Finds the opening delimiter for a closing delimiter `d` that ends at `closingEnd`.
    private func match(_ d: [UInt16], closingEnd: Int, in u: [UInt16], paragraphStart: Int) -> Int? {
        let k = d.count
        let c = d[0]
        let closeStart = closingEnd - k
        guard closeStart >= paragraphStart + k + 1, Array(u[closeStart..<closingEnd]) == d else { return nil }
        // Exact closing run; content must not end with whitespace or a backslash.
        let last = u[closeStart - 1]
        guard last != c, !Unit.isWhitespace(last), last != Unit.backslash else { return nil }

        // Nearest opening delimiter to the left, within the paragraph.
        var o = closeStart - k
        while o >= paragraphStart {
            if Unit.isParagraphSeparator(u[o + k - 1]) { return nil }
            if Array(u[o..<(o + k)]) == d {
                let contentStart = o + k
                guard contentStart < closeStart else { o -= 1; continue }
                let before: UInt16? = o > paragraphStart ? u[o - 1] : nil
                let first = u[contentStart]
                let validOpener = before != c && first != c && !Unit.isWhitespace(first)
                    && !(before.map(Unit.isWordCharacter) ?? false) && before != Unit.backslash
                if validOpener {
                    let content = Array(u[contentStart..<closeStart])
                    guard !content.contains(subsequence: d) else { return nil }
                    return o
                }
            }
            o -= 1
        }
        return nil
    }

    /// Characters after a closing `~~` that complete strikethrough.
    private func isClosingFollower(_ u: UInt16) -> Bool {
        if Unit.isWhitespace(u) { return true }
        guard u < 0x80, u != 0x7E /* ~ */ else { return false }
        return !Unit.isWordCharacter(u)
    }
}

extension Array where Element: Equatable {
    func contains(subsequence s: [Element]) -> Bool {
        guard !s.isEmpty, s.count <= count else { return false }
        for i in 0...(count - s.count) where Array(self[i..<(i + s.count)]) == s { return true }
        return false
    }
}
