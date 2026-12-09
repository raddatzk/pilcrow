import ApplicationServices
import Foundation

/// Errors from the Accessibility layer, typed so callers can tell "Notes went away" from
/// "Notes doesn't support this" from "we are not trusted".
public enum NotesAXError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Notes is not running.
    case notesNotRunning
    /// The process is not a trusted Accessibility client.
    case notTrusted
    /// The element no longer exists (note closed, Notes quit or relaunched).
    case invalidElement
    /// Notes did not answer in time or is busy.
    case cannotComplete
    /// Attribute, parameterized attribute or action is not supported by the element.
    case unsupported(String)
    /// The element answered with a value of an unexpected type.
    case unexpectedValue(String)
    /// A menu item for a command could not be found.
    case menuItemNotFound(String)
    /// Any other AXError.
    case failure(String, Int32)

    init(_ error: AXError, _ what: String) {
        switch error {
        case .apiDisabled: self = .notTrusted
        case .invalidUIElement: self = .invalidElement
        case .cannotComplete: self = .cannotComplete
        case .attributeUnsupported, .parameterizedAttributeUnsupported, .actionUnsupported,
             .notificationUnsupported, .noValue:
            self = .unsupported(what)
        default: self = .failure(what, error.rawValue)
        }
    }

    public var description: String {
        switch self {
        case .notesNotRunning: "Notes is not running"
        case .notTrusted: "not trusted for Accessibility"
        case .invalidElement: "element is gone"
        case .cannotComplete: "Notes did not respond"
        case .unsupported(let w): "unsupported: \(w)"
        case .unexpectedValue(let w): "unexpected value for \(w)"
        case .menuItemNotFound(let w): "menu item not found: \(w)"
        case .failure(let w, let code): "\(w) failed (\(code))"
        }
    }
}

/// A Sendable, Hashable handle for an `AXUIElement`.
/// `AXUIElement` is an immutable CF reference that may be used from any thread.
public struct AXElement: @unchecked Sendable, Hashable {
    public let raw: AXUIElement

    public init(_ raw: AXUIElement) { self.raw = raw }

    public static func application(pid: pid_t) -> AXElement {
        AXElement(AXUIElementCreateApplication(pid))
    }

    /// Sets the messaging timeout for all Accessibility calls of this process.
    public static func setGlobalMessagingTimeout(_ seconds: Float) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds)
    }

    public static func == (a: AXElement, b: AXElement) -> Bool { CFEqual(a.raw, b.raw) }
    public func hash(into hasher: inout Hasher) { hasher.combine(CFHash(raw)) }

    // MARK: Attributes

    public func value(_ attribute: String) throws -> CFTypeRef {
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(raw, attribute as CFString, &v)
        guard err == .success else { throw NotesAXError(err, attribute) }
        guard let v else { throw NotesAXError.unsupported(attribute) }
        return v
    }

    /// The value, or `nil` if the attribute is missing or the call fails.
    public func optionalValue(_ attribute: String) -> CFTypeRef? {
        try? value(attribute)
    }

    public func string(_ attribute: String) throws -> String {
        guard let s = try value(attribute) as? String else { throw NotesAXError.unexpectedValue(attribute) }
        return s
    }

    public func optionalString(_ attribute: String) -> String? {
        optionalValue(attribute) as? String
    }

    public func int(_ attribute: String) throws -> Int {
        guard let n = try value(attribute) as? NSNumber else { throw NotesAXError.unexpectedValue(attribute) }
        return n.intValue
    }

    public func optionalInt(_ attribute: String) -> Int? {
        (optionalValue(attribute) as? NSNumber)?.intValue
    }

    public func bool(_ attribute: String) -> Bool {
        (optionalValue(attribute) as? NSNumber)?.boolValue ?? false
    }

    public func element(_ attribute: String) -> AXElement? {
        guard let v = optionalValue(attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXElement(v as! AXUIElement)
    }

    public var children: [AXElement] {
        ((optionalValue(kAXChildrenAttribute) as? [AXUIElement]) ?? []).map(AXElement.init)
    }

    public var role: String? { optionalString(kAXRoleAttribute) }

    public func range(_ attribute: String) throws -> NSRange {
        let v = try value(attribute)
        guard let r = Self.decodeRange(v) else { throw NotesAXError.unexpectedValue(attribute) }
        return r
    }

    public func set(_ attribute: String, _ newValue: CFTypeRef) throws {
        let err = AXUIElementSetAttributeValue(raw, attribute as CFString, newValue)
        guard err == .success else { throw NotesAXError(err, attribute) }
    }

    public func setRange(_ attribute: String, _ range: NSRange) throws {
        try set(attribute, Self.encodeRange(range))
    }

    // MARK: Parameterized attributes

    public func value(_ attribute: String, parameter: CFTypeRef) throws -> CFTypeRef {
        var v: CFTypeRef?
        let err = AXUIElementCopyParameterizedAttributeValue(raw, attribute as CFString, parameter, &v)
        guard err == .success else { throw NotesAXError(err, attribute) }
        guard let v else { throw NotesAXError.unsupported(attribute) }
        return v
    }

    public func value(_ attribute: String, range: NSRange) throws -> CFTypeRef {
        try value(attribute, parameter: Self.encodeRange(range))
    }

    // MARK: Actions

    public func perform(_ action: String) throws {
        let err = AXUIElementPerformAction(raw, action as CFString)
        guard err == .success else { throw NotesAXError(err, action) }
    }

    // MARK: AXValue coding

    public static func encodeRange(_ r: NSRange) -> AXValue {
        var cf = CFRange(location: r.location, length: r.length)
        return AXValueCreate(.cfRange, &cf)!
    }

    public static func decodeRange(_ v: CFTypeRef) -> NSRange? {
        guard CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var cf = CFRange()
        guard AXValueGetValue(v as! AXValue, .cfRange, &cf) else { return nil }
        return NSRange(location: cf.location, length: cf.length)
    }

    public static func decodeRect(_ v: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        guard AXValueGetValue(v as! AXValue, .cgRect, &r) else { return nil }
        return r
    }
}
