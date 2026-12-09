import AppKit
import ApplicationServices

// Minimal AX helpers for the spike. Deliberately untyped/loose; the real NotesAX module
// will get proper typed errors.

enum AX {
    static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(el, name as CFString, &v)
        return err == .success ? v : nil
    }

    static func attrResult(_ el: AXUIElement, _ name: String) -> (AXError, CFTypeRef?) {
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(el, name as CFString, &v)
        return (err, v)
    }

    static func string(_ el: AXUIElement, _ name: String) -> String? {
        attr(el, name) as? String
    }

    static func int(_ el: AXUIElement, _ name: String) -> Int? {
        (attr(el, name) as? NSNumber)?.intValue
    }

    static func children(_ el: AXUIElement) -> [AXUIElement] {
        (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    static func element(_ el: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = attr(el, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func names(_ el: AXUIElement) -> [String] {
        var v: CFArray?
        AXUIElementCopyAttributeNames(el, &v)
        return (v as? [String]) ?? []
    }

    static func paramNames(_ el: AXUIElement) -> [String] {
        var v: CFArray?
        AXUIElementCopyParameterizedAttributeNames(el, &v)
        return (v as? [String]) ?? []
    }

    static func actions(_ el: AXUIElement) -> [String] {
        var v: CFArray?
        AXUIElementCopyActionNames(el, &v)
        return (v as? [String]) ?? []
    }

    static func param(_ el: AXUIElement, _ name: String, _ p: CFTypeRef) -> (AXError, CFTypeRef?) {
        var v: CFTypeRef?
        let err = AXUIElementCopyParameterizedAttributeValue(el, name as CFString, p, &v)
        return (err, v)
    }

    static func range(_ v: CFTypeRef?) -> CFRange? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        return AXValueGetValue(v as! AXValue, .cfRange, &r) ? r : nil
    }

    static func rect(_ v: CFTypeRef?) -> CGRect? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        return AXValueGetValue(v as! AXValue, .cgRect, &r) ? r : nil
    }

    static func rangeValue(_ loc: Int, _ len: Int) -> AXValue {
        var r = CFRange(location: loc, length: len)
        return AXValueCreate(.cfRange, &r)!
    }

    static func set(_ el: AXUIElement, _ name: String, _ v: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(el, name as CFString, v)
    }

    static func press(_ el: AXUIElement, _ action: String = kAXPressAction) -> AXError {
        AXUIElementPerformAction(el, action as CFString)
    }

    /// Short, content-free description of a value for attribute dumps.
    static func describe(_ v: CFTypeRef?, showText: Bool) -> String {
        guard let v else { return "nil" }
        let tid = CFGetTypeID(v)
        if tid == AXUIElementGetTypeID() {
            let e = v as! AXUIElement
            return "<\(string(e, kAXRoleAttribute) ?? "?")>"
        }
        if tid == AXValueGetTypeID() {
            if let r = range(v) { return "range(\(r.location),\(r.length))" }
            if let r = rect(v) { return "rect(\(r))" }
            return "AXValue"
        }
        if let s = v as? String {
            return showText ? "\"\(s.prefix(200))\"" : "string(len=\(s.utf16.count))"
        }
        if let n = v as? NSNumber { return n.stringValue }
        if let a = v as? [Any] { return "array(\(a.count))" }
        if v is NSAttributedString { return "attributedString" }
        return String(describing: type(of: v))
    }
}

extension AXError {
    var name: String {
        switch self {
        case .success: "success"
        case .failure: "failure"
        case .illegalArgument: "illegalArgument"
        case .invalidUIElement: "invalidUIElement"
        case .invalidUIElementObserver: "invalidUIElementObserver"
        case .cannotComplete: "cannotComplete"
        case .attributeUnsupported: "attributeUnsupported"
        case .actionUnsupported: "actionUnsupported"
        case .notificationUnsupported: "notificationUnsupported"
        case .notImplemented: "notImplemented"
        case .notificationAlreadyRegistered: "notificationAlreadyRegistered"
        case .notificationNotRegistered: "notificationNotRegistered"
        case .apiDisabled: "apiDisabled"
        case .noValue: "noValue"
        case .parameterizedAttributeUnsupported: "parameterizedAttributeUnsupported"
        case .notEnoughPrecision: "notEnoughPrecision"
        @unknown default: "unknown(\(rawValue))"
        }
    }
}
