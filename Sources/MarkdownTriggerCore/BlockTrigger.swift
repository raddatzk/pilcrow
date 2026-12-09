/// Block-level Markdown triggers, typed at the start of a paragraph.
///
/// Heading levels follow Notes' own "Paste as Markdown": `#` is Title, `##` Heading and
/// `###` Subheading.
public enum BlockTrigger: String, CaseIterable, Codable, Sendable {
    /// `# ` + Space
    case title
    /// `## ` + Space
    case heading
    /// `### ` + Space
    case subheading
    /// `> ` + Space
    case blockQuote
    /// `[] `, `[ ] `, `- [ ] `, `* [ ] ` + Space
    case checklist
    /// ```` ``` ```` (optionally followed by a language tag) + Return
    case codeBlock
    /// `---` + Return (also `—`, which Smart Dashes turns `---` into)
    case divider

    /// The Notes formatting this trigger produces.
    public var style: BlockStyle {
        switch self {
        case .title: .title
        case .heading: .heading
        case .subheading: .subheading
        case .blockQuote: .blockQuote
        case .checklist: .checklist
        case .codeBlock: .monostyled
        case .divider: .divider
        }
    }

    /// The key that completes the trigger.
    public var activation: Activation {
        switch self {
        case .title, .heading, .subheading, .blockQuote, .checklist: .space
        case .codeBlock, .divider: .newline
        }
    }

    public enum Activation: Sendable { case space, newline }
}

/// Paragraph formats in Notes that block triggers map to.
public enum BlockStyle: String, CaseIterable, Sendable {
    case title, heading, subheading, blockQuote, checklist, monostyled, divider
}

/// What the caller has to do in the document: delete `deleteRange`, then apply `style` to the
/// paragraph at `deleteRange.location`.
///
/// Deleting first matters: when a paragraph contains nothing but the prefix, applying the
/// style first and deleting afterwards leaves an empty paragraph, and Notes resets an empty
/// paragraph to body text (measured on Notes 4.13). For Return triggers the deleted range
/// includes the paragraph break, so the style lands on the paragraph after it.
public struct BlockAction: Equatable, Sendable {
    public var trigger: BlockTrigger
    /// Markdown characters to remove, absolute UTF-16 range in the document.
    public var deleteRange: TextRange

    public var style: BlockStyle { trigger.style }

    public init(trigger: BlockTrigger, deleteRange: TextRange) {
        self.trigger = trigger
        self.deleteRange = deleteRange
    }
}

/// Decides whether the character just typed completes a block trigger.
public struct BlockTriggerDetector: Sendable {
    /// How many UTF-16 units before the caret callers should pass in `TypingContext`.
    /// Enough for the longest prefix plus a language tag after ```` ``` ````, plus the
    /// paragraph break in front of it.
    public static let lookbehind = 32

    public var enabled: Set<BlockTrigger>

    public init(enabled: Set<BlockTrigger> = Set(BlockTrigger.allCases)) {
        self.enabled = enabled
    }

    /// Like `detect(_:)`, but for the case where the last `insertedLength` UTF-16 units were
    /// inserted in one go (fast typing can coalesce several keystrokes into one change).
    /// A trigger counts only if its completing Space/Return is among the inserted units;
    /// characters typed after it stay in place (the caller keeps the caret after them).
    public func detect(_ context: TypingContext, insertedLength: Int) -> BlockAction? {
        let units = Array(context.textBeforeCaret.utf16)
        guard insertedLength > 0 else { return nil }
        let earliestCut = max(1, units.count - insertedLength + 1)
        var cut = units.count
        while cut >= earliestCut {
            let last = units[cut - 1]
            if last == Unit.space || Unit.isParagraphSeparator(last) {
                // Cutting right after an ASCII unit never splits a surrogate pair.
                let prefix = String(decoding: units[..<cut], as: UTF16.self)
                if let action = detect(TypingContext(textBeforeCaret: prefix, start: context.start)) {
                    return action
                }
            }
            cut -= 1
        }
        return nil
    }

    public func detect(_ context: TypingContext) -> BlockAction? {
        let units = Array(context.textBeforeCaret.utf16)
        guard let last = units.last else { return nil }

        if last == Unit.space {
            return detectSpaceTrigger(units, start: context.start)
        }
        if Unit.isParagraphSeparator(last) {
            return detectNewlineTrigger(units, start: context.start)
        }
        return nil
    }

    // MARK: Space triggers

    private static let spacePrefixes: [(prefix: [UInt16], trigger: BlockTrigger)] = {
        let table: [(String, BlockTrigger)] = [
            ("# ", .title),
            ("## ", .heading),
            ("### ", .subheading),
            ("> ", .blockQuote),
            ("[] ", .checklist),
            ("[ ] ", .checklist),
            ("- [ ] ", .checklist),
            ("* [ ] ", .checklist),
        ]
        return table.map { (Array($0.0.utf16), $0.1) }
    }()

    private func detectSpaceTrigger(_ units: [UInt16], start: Int) -> BlockAction? {
        guard let p = paragraphStart(in: units, before: units.count, documentStart: start == 0) else {
            return nil
        }
        let paragraph = Array(units[p...])
        guard let match = Self.spacePrefixes.first(where: { $0.prefix == paragraph }),
              enabled.contains(match.trigger) else { return nil }
        return BlockAction(
            trigger: match.trigger,
            deleteRange: TextRange(location: start + p, length: paragraph.count)
        )
    }

    // MARK: Return triggers

    private static let fence = Array("```".utf16)
    private static let dividers: [[UInt16]] = ["---", "\u{2014}", "\u{2014}-"].map { Array($0.utf16) }

    private func detectNewlineTrigger(_ units: [UInt16], start: Int) -> BlockAction? {
        let breakIndex = units.count - 1
        guard let p = paragraphStart(in: units, before: breakIndex, documentStart: start == 0) else {
            return nil
        }
        var content = Array(units[p..<breakIndex])
        while let l = content.last, l == Unit.space || l == Unit.tab { content.removeLast() }

        let trigger: BlockTrigger
        if content.starts(with: Self.fence), Self.isLanguageTag(content.dropFirst(Self.fence.count)) {
            trigger = .codeBlock
        } else if Self.dividers.contains(content) {
            trigger = .divider
        } else {
            return nil
        }
        guard enabled.contains(trigger) else { return nil }
        return BlockAction(
            trigger: trigger,
            // The paragraph text including trailing blanks and the break just typed.
            deleteRange: TextRange(location: start + p, length: units.count - p)
        )
    }

    /// Letters, digits and `+ # . _ -` (e.g. `swift`, `c++`, `objective-c`), possibly empty.
    private static func isLanguageTag(_ units: ArraySlice<UInt16>) -> Bool {
        units.allSatisfy { u in
            (0x30...0x39).contains(u) || (0x41...0x5A).contains(u) || (0x61...0x7A).contains(u)
                || u == 0x2B || u == 0x23 || u == 0x2E || u == 0x5F || u == 0x2D
        }
    }

    // MARK: Helpers

    /// Index of the first unit of the paragraph that contains index `end - 1`, searching
    /// only `units[..<end]`. Returns `nil` if no paragraph break is in reach and the text
    /// does not start at the beginning of the document.
    private func paragraphStart(in units: [UInt16], before end: Int, documentStart: Bool) -> Int? {
        var i = end - 1
        while i >= 0 {
            if Unit.isParagraphSeparator(units[i]) { return i + 1 }
            i -= 1
        }
        return documentStart ? 0 : nil
    }
}
