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

    /// A value that changes when the formatting of the characters in `range` changes
    /// (paragraph style, font, list/checklist attributes), and only then: text typed elsewhere
    /// does not affect it. For an empty range (e.g. an empty last paragraph) it falls back to
    /// the caret frame at `range.location`, which follows the paragraph style's font and indent.
    /// Used to confirm that an asynchronous menu action has landed.
    public func formattingSignature(of range: NSRange) -> String {
        if range.length > 0,
           let a = try? element.value(kAXAttributedStringForRangeParameterizedAttribute, range: range) as? NSAttributedString {
            return a.description
        }
        return bounds(for: NSRange(location: range.location, length: 0)).map { "caret \($0)" } ?? "-"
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
