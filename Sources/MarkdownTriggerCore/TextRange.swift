/// A range in a document, measured in UTF-16 code units: the same unit as `NSRange`,
/// `CFRange` and every Accessibility text range (`AXSelectedTextRange`, `AXStringForRange`, …).
public struct TextRange: Equatable, Hashable, Sendable, CustomStringConvertible {
    public var location: Int
    public var length: Int

    public init(location: Int, length: Int) {
        precondition(location >= 0 && length >= 0, "TextRange must not be negative")
        self.location = location
        self.length = length
    }

    public var upperBound: Int { location + length }

    public var description: String { "(\(location),\(length))" }
}

extension String {
    /// Number of UTF-16 code units, i.e. the length Accessibility and `NSString` report.
    @inlinable public var utf16Length: Int { utf16.count }
}
