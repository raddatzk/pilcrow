import ApplicationServices
import Foundation

/// The text view of a note body (`AXTextArea` with identifier `Note[id=…]`).
///
/// Everything else that can hold focus in Notes (search field, sidebar, note list, table
/// cells) has a different role or identifier and is rejected by `init?`.
public struct NoteTextArea: Sendable, Hashable {
    public let element: AXElement
    /// `Note[id=<UUID>]`, changes when another note is shown in the same view.
    public let identifier: String

    public static let identifierPrefix = "Note["

    public init?(_ element: AXElement) {
        guard element.role == (kAXTextAreaRole as String),
              let id = element.optionalString(kAXIdentifierAttribute),
              id.hasPrefix(Self.identifierPrefix) else { return nil }
        self.element = element
        self.identifier = id
    }

    /// The note body that currently has keyboard focus in Notes, if any.
    public static func focused(in app: AXElement) -> NoteTextArea? {
        app.element(kAXFocusedUIElementAttribute).flatMap(NoteTextArea.init)
    }

    // MARK: Reading

    public func characterCount() throws -> Int {
        try element.int(kAXNumberOfCharactersAttribute)
    }

    public func selectedRange() throws -> NSRange {
        try element.range(kAXSelectedTextRangeAttribute)
    }

    /// Range of uncommitted input-method text (dead keys, IME). Empty when nothing is composed.
    public func markedRange() -> NSRange? {
        element.optionalValue("AXTextInputMarkedRange").flatMap(AXElement.decodeRange)
    }

    public func string(in range: NSRange) throws -> String {
        guard let s = try element.value(kAXStringForRangeParameterizedAttribute, range: range) as? String else {
            throw NotesAXError.unexpectedValue(kAXStringForRangeParameterizedAttribute)
        }
        return s
    }

    /// Frame of the given range in screen coordinates (top-left origin), e.g. the caret.
    public func bounds(for range: NSRange) -> CGRect? {
        (try? element.value(kAXBoundsForRangeParameterizedAttribute, range: range)).flatMap(AXElement.decodeRect)
    }

    /// Character formats present on *every* character in `range`, or `nil` if Notes does not
    /// report attributes for it (e.g. inside a block quote) or the range is empty.
    ///
    /// Bold is the emphasized/bold weight of the font (headings and subheadings count as
    /// bold, as they are in Notes); italic is an italic font; strikethrough the
    /// `AXStrikethrough` attribute.
    public func characterFormats(in range: NSRange) -> CharacterFormats? {
        guard range.length > 0,
              let a = try? element.value(kAXAttributedStringForRangeParameterizedAttribute, range: range) as? NSAttributedString,
              a.length > 0 else { return nil }
        var common: CharacterFormats = [.bold, .italic, .strikethrough]
        var sawFont = false
        a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { attrs, _, _ in
            var here: CharacterFormats = []
            if let font = attrs[NSAttributedString.Key("AXFont")] as? [String: Any],
               let name = font["AXFontName"] as? String {
                sawFont = true
                if ["Emphasized", "Bold", "Semibold", "Heavy", "Black"].contains(where: name.contains) { here.insert(.bold) }
                if name.contains("Italic") || name.contains("Oblique") { here.insert(.italic) }
            }
            if (attrs[NSAttributedString.Key("AXStrikethrough")] as? Bool) == true
                || (attrs[NSAttributedString.Key("AXStrikethrough")] as? NSNumber)?.boolValue == true {
                here.insert(.strikethrough)
            }
            common.formIntersection(here)
        }
        return sawFont ? common : nil
    }

    // MARK: Writing

    public func setSelectedRange(_ range: NSRange) throws {
        try element.setRange(kAXSelectedTextRangeAttribute, range)
    }

    /// Replaces the current selection (inserts at the caret when it is empty).
    public func replaceSelection(with text: String) throws {
        try element.set(kAXSelectedTextAttribute, text as CFString)
    }
}

/// Character formats that inline triggers produce.
public struct CharacterFormats: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let bold = CharacterFormats(rawValue: 1)
    public static let italic = CharacterFormats(rawValue: 2)
    public static let strikethrough = CharacterFormats(rawValue: 4)
}
