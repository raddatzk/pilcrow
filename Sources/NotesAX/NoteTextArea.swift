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

    /// A value that changes when the formatting at `location` changes: character count,
    /// caret frame and the attributed text of up to `length` characters.
    /// Used to confirm that an asynchronous menu action has landed.
    public func styleSignature(at location: Int, length: Int) -> String {
        let count = (try? characterCount()) ?? -1
        let caret = bounds(for: NSRange(location: location, length: 0)).map { "\($0)" } ?? "-"
        let clamped = max(0, min(length, count - location))
        var attributed = ""
        if clamped > 0,
           let a = try? element.value(kAXAttributedStringForRangeParameterizedAttribute,
                                      range: NSRange(location: location, length: clamped)) as? NSAttributedString {
            attributed = a.description
        }
        return "\(count)|\(caret)|\(attributed)"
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
