import Foundation

/// The slash command that opens the template picker: `/` typed at the start of a paragraph
/// or after whitespace, followed by a query (`/meet`).
///
/// The `/` and the query stay ordinary text in the note while the picker is open; the
/// picker filters by the query. A slash inside a word (`and/or`, URLs, dates like
/// `12/09`) does not open it.
public enum SlashCommand {
    /// Longest query the picker follows; anything longer is ordinary text.
    public static let maxQueryLength = 40

    /// Location of a `/` among the last `insertedLength` units that opens the picker, or `nil`.
    /// If several qualify, the last one counts. Characters typed after it are the query.
    public static func detect(_ context: TypingContext, insertedLength: Int = 1) -> Int? {
        let u = Array(context.textBeforeCaret.utf16)
        guard insertedLength > 0 else { return nil }
        let firstInserted = max(0, u.count - insertedLength)
        for i in stride(from: u.count - 1, through: firstInserted, by: -1) where u[i] == slash {
            let opensHere: Bool
            if i == 0 {
                opensHere = context.start == 0
            } else {
                let before = u[i - 1]
                opensHere = Unit.isWhitespace(before) || before == 0xFFFC
            }
            guard opensHere else { continue }
            // What follows must still be a valid query.
            let rest = String(decoding: u[(i + 1)...], as: UTF16.self)
            guard query(fromTextAfterSlash: rest) != nil else { continue }
            return context.start + i
        }
        return nil
    }

    /// The query, given the text between the `/` and the caret, or `nil` if the picker
    /// should close (whitespace, a line break or another `/` typed, or too long).
    public static func query(fromTextAfterSlash text: String) -> String? {
        guard text.utf16.count <= maxQueryLength else { return nil }
        for u in text.utf16 where Unit.isWhitespace(u) || u == slash {
            return nil
        }
        return text
    }

    private static let slash: UInt16 = 0x2F
}

/// Orders template names for a query.
public enum TemplateMatcher {
    /// Names that match `query`, best first:
    /// 1. the name starts with the query,
    /// 2. a word in the name starts with it,
    /// 3. the name contains it.
    /// Within each group alphabetical. Case and diacritics are ignored. An empty query
    /// returns all names alphabetically.
    public static func rank(_ names: [String], query: String) -> [String] {
        let sorted = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let q = fold(query)
        guard !q.isEmpty else { return sorted }
        var prefix: [String] = [], word: [String] = [], contains: [String] = []
        for name in sorted {
            let n = fold(name)
            if n.hasPrefix(q) {
                prefix.append(name)
            } else if n.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(q) }) {
                word.append(name)
            } else if n.contains(q) {
                contains.append(name)
            }
        }
        return prefix + word + contains
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
