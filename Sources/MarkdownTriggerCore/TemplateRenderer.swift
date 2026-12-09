import Foundation

/// Fills in a template's placeholders.
///
/// | Placeholder | Result |
/// |---|---|
/// | `{{date}}` | `2026-12-09` (ISO 8601) |
/// | `{{time}}` | `14:05` |
/// | `{{datetime}}` | `2026-12-09 14:05` |
/// | `{{weekday}}` | `Wednesday`, in the current language |
/// | `{{date:FORMAT}}` | the date in a `DateFormatter` pattern, e.g. `{{date:d. MMMM yyyy}}` |
/// | `{{clipboard}}` | the plain text on the clipboard before the insertion |
/// | `{{cursor}}` | where the caret goes afterwards (first occurrence; others are removed) |
///
/// Unknown placeholders stay as they are. Placeholder names are case-insensitive and may
/// have spaces inside the braces (`{{ date }}`).
public struct TemplateRenderer: Sendable {
    /// Marks the cursor position in the rendered Markdown: U+2063 INVISIBLE SEPARATOR. It
    /// survives Notes' "Paste as Markdown" unchanged (measured on Notes 4.13), practically
    /// never occurs in notes, and draws nothing. The caller removes it after inserting;
    /// that removal is its own undo step, and if it is undone the marker stays invisible
    /// (a private-use character showed up as a box).
    public static let cursorMarker: Character = "\u{2063}"

    public var date: Date
    public var clipboard: String?
    public var locale: Locale
    public var timeZone: TimeZone

    public init(date: Date = Date(), clipboard: String? = nil, locale: Locale = .current, timeZone: TimeZone = .current) {
        self.date = date
        self.clipboard = clipboard
        self.locale = locale
        self.timeZone = timeZone
    }

    public func render(_ template: String) -> String {
        var out = ""
        var rest = Substring(template)
        var cursorPlaced = false
        while let open = rest.range(of: "{{") {
            out += rest[..<open.lowerBound]
            guard let close = rest[open.upperBound...].range(of: "}}") else {
                rest = rest[open.lowerBound...]
                break
            }
            let body = rest[open.upperBound..<close.lowerBound]
            let original = rest[open.lowerBound..<close.upperBound]
            if body.contains("\n") || body.contains("{{") {
                // Not a placeholder; keep the braces and continue after them.
                out += "{{"
                rest = rest[open.upperBound...]
                continue
            }
            if let value = value(for: body, cursorPlaced: &cursorPlaced) {
                out += value
            } else {
                out += original
            }
            rest = rest[close.upperBound...]
        }
        out += rest
        return out
    }

    private func value(for body: Substring, cursorPlaced: inout Bool) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let name = parts[0].lowercased()
        switch (name, parts.count) {
        case ("date", 1): return format("yyyy-MM-dd", posix: true)
        case ("time", 1): return format("HH:mm", posix: true)
        case ("datetime", 1): return format("yyyy-MM-dd HH:mm", posix: true)
        case ("weekday", 1): return format("EEEE", posix: false)
        case ("date", 2):
            let pattern = String(parts[1])
            return pattern.isEmpty ? nil : format(pattern, posix: false)
        case ("clipboard", 1): return clipboard ?? ""
        case ("cursor", 1):
            defer { cursorPlaced = true }
            return cursorPlaced ? "" : String(Self.cursorMarker)
        default: return nil
        }
    }

    private func format(_ pattern: String, posix: Bool) -> String {
        let f = DateFormatter()
        f.locale = posix ? Locale(identifier: "en_US_POSIX") : locale
        f.timeZone = timeZone
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = pattern
        return f.string(from: date)
    }
}
