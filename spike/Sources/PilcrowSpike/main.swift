import AppKit
import ApplicationServices
import QuartzCore

// PilcrowSpike — Phase 1 probe. Launched through LaunchServices (`open`) so TCC attributes
// it to its own bundle. Commands are separated by "+" and run in order, e.g.
//   open -W -n --stdout out.txt PilcrowSpike.app --args status + focus + line --text
// Note text is only printed with --text (spike runs against a dedicated test note).

setvbuf(stdout, nil, _IOLBF, 0)

func out(_ s: String) {
    print(s)
    fflush(stdout)
}

let notesBundleID = "com.apple.Notes"
let t0 = CACurrentMediaTime()
func ms() -> String { String(format: "%8.1fms", (CACurrentMediaTime() - t0) * 1000) }

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
enum Spike {
    static var showText = false
    static var observer: AXObserver?
    static var tap: CFMachPort?

    // MARK: Notes lookup

    static func notesApp() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: notesBundleID).first
    }

    static func notesElement() -> AXUIElement? {
        guard let app = notesApp() else { out("! Notes is not running"); return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 2.0)
        return el
    }

    static func focused() -> AXUIElement? {
        guard let app = notesElement() else { return nil }
        let (err, v) = AX.attrResult(app, kAXFocusedUIElementAttribute)
        guard err == .success, let v else { out("! focused element: \(err.name)"); return nil }
        return (v as! AXUIElement)
    }

    // MARK: Commands

    static func status() {
        out("AXIsProcessTrusted: \(AXIsProcessTrusted())")
        out("AXIsProcessTrustedWithOptions(prompt:false): \(AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": false] as CFDictionary))")
        out("CGPreflightListenEventAccess (Input Monitoring): \(CGPreflightListenEventAccess())")
        out("CGPreflightPostEventAccess: \(CGPreflightPostEventAccess())")
        out("Notes running: \(notesApp() != nil), frontmost: \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
        if let app = notesElement() {
            let (err, _) = AX.attrResult(app, kAXRoleAttribute)
            out("AX read of Notes app role: \(err.name)")
        }
    }

    static func prompt(withTargetKey: Bool) {
        var opts: [String: Any] = ["AXTrustedCheckOptionPrompt": true]
        if withTargetKey {
            // The brief mentions this key; it is NOT in the 27.2 SDK. Passing it as a raw
            // string shows whether the system honours it anyway.
            opts["AXTrustedCheckOptionTargetBundleIdentifier"] = notesBundleID
        }
        out("AXIsProcessTrustedWithOptions(prompt:true\(withTargetKey ? ", target:Notes" : "")): \(AXIsProcessTrustedWithOptions(opts as CFDictionary))")
    }

    static func dumpElement(_ el: AXUIElement, indent: String = "") {
        for n in AX.names(el).sorted() {
            let (err, v) = AX.attrResult(el, n)
            out("\(indent)  \(n) = \(err == .success ? AX.describe(v, showText: showText) : "<\(err.name)>")")
        }
        out("\(indent)  param: \(AX.paramNames(el).sorted().joined(separator: ", "))")
        out("\(indent)  actions: \(AX.actions(el).joined(separator: ", "))")
    }

    static func focus() {
        guard let el = focused() else { return }
        out("Focused element in Notes:")
        dumpElement(el)
        var cur: AXUIElement? = AX.element(el, kAXParentAttribute)
        var depth = 0
        while let p = cur, depth < 8 {
            out("  parent[\(depth)]: role=\(AX.string(p, kAXRoleAttribute) ?? "?") subrole=\(AX.string(p, kAXSubroleAttribute) ?? "-") id=\(AX.string(p, kAXIdentifierAttribute) ?? "-") desc=\(AX.string(p, kAXDescriptionAttribute) ?? "-")")
            cur = AX.element(p, kAXParentAttribute)
            depth += 1
        }
    }

    static func line() {
        guard let el = focused() else { return }
        func timed<T>(_ label: String, _ f: () -> T) -> T {
            let s = CACurrentMediaTime()
            let r = f()
            out(String(format: "  [%6.2f ms] %@", (CACurrentMediaTime() - s) * 1000, label))
            return r
        }
        let role = AX.string(el, kAXRoleAttribute) ?? "?"
        out("role=\(role)")
        let n = timed("AXNumberOfCharacters") { AX.int(el, kAXNumberOfCharactersAttribute) }
        let sel = timed("AXSelectedTextRange") { AX.range(AX.attr(el, kAXSelectedTextRangeAttribute)) }
        let lineNo = timed("AXInsertionPointLineNumber") { AX.int(el, kAXInsertionPointLineNumberAttribute) }
        out("  chars=\(n.map(String.init) ?? "nil") selection=\(sel.map { "(\($0.location),\($0.length))" } ?? "nil") insertionLine=\(lineNo.map(String.init) ?? "nil")")
        if let sel {
            let (e1, lfi) = timed("AXLineForIndex") { AX.param(el, kAXLineForIndexParameterizedAttribute, sel.location as CFNumber) }
            out("  lineForIndex(\(sel.location)) = \(e1 == .success ? AX.describe(lfi, showText: false) : e1.name)")
            let (e2, para) = timed("AXRangeForIndex") { AX.param(el, kAXRangeForIndexParameterizedAttribute, sel.location as CFNumber) }
            out("  rangeForIndex = \(e2 == .success ? AX.describe(para, showText: false) : e2.name)")
            let (e3, style) = timed("AXStyleRangeForIndex") { AX.param(el, kAXStyleRangeForIndexParameterizedAttribute, sel.location as CFNumber) }
            out("  styleRangeForIndex = \(e3 == .success ? AX.describe(style, showText: false) : e3.name)")
            let (e5, bounds) = timed("AXBoundsForRange(selection)") { AX.param(el, kAXBoundsForRangeParameterizedAttribute, AX.rangeValue(sel.location, max(sel.length, 0))) }
            out("  boundsForRange = \(e5 == .success ? AX.describe(bounds, showText: false) : e5.name)")
        }
        if let lineNo {
            let (e4, lr) = timed("AXRangeForLine") { AX.param(el, kAXRangeForLineParameterizedAttribute, lineNo as CFNumber) }
            out("  rangeForLine(\(lineNo)) = \(e4 == .success ? AX.describe(lr, showText: false) : e4.name)")
            if let r = AX.range(lr) {
                let (e6, s) = timed("AXStringForRange(line)") { AX.param(el, kAXStringForRangeParameterizedAttribute, AX.rangeValue(r.location, r.length)) }
                out("  stringForRange(line) = \(e6 == .success ? AX.describe(s, showText: showText) : e6.name)")
                let (e7, ats) = timed("AXAttributedStringForRange(line)") { AX.param(el, kAXAttributedStringForRangeParameterizedAttribute, AX.rangeValue(r.location, r.length)) }
                if e7 == .success, let a = ats as? NSAttributedString {
                    var runs: [String] = []
                    a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { attrs, range, _ in
                        let keys = attrs.keys.map(\.rawValue).sorted().joined(separator: ",")
                        var extra = ""
                        if let f = attrs[NSAttributedString.Key("AXFont")] as? [String: Any] {
                            extra = " font=\(f["AXFontName"] ?? "?")/\(f["AXFontSize"] ?? "?")"
                        }
                        for k in ["AXStyleName", "AXStrikethrough", "AXUnderline", "AXListItemPrefix", "AXListItemLevel", "AXBlockQuoteLevel", "AXLink"] {
                            if let v = attrs[NSAttributedString.Key(k)] { extra += " \(k)=\("\(v)".prefix(40))" }
                        }
                        runs.append("[\(range.location),\(range.length)] {\(keys)}\(extra)")
                    }
                    out("  attributed runs: \(runs.joined(separator: " | "))")
                } else {
                    out("  attributedStringForRange = \(e7.name)")
                }
            }
        }
        // Compare with the cost of reading the whole value.
        _ = timed("AXValue (whole note)") { AX.attr(el, kAXValueAttribute) }
    }

    static func select(_ loc: Int, _ len: Int) {
        guard let el = focused() else { return }
        let err = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(loc, len))
        out("set AXSelectedTextRange(\(loc),\(len)): \(err.name); now \(AX.describe(AX.attr(el, kAXSelectedTextRangeAttribute), showText: false))")
    }

    static func setSelectedText(_ s: String) {
        guard let el = focused() else { return }
        let s = s.replacingOccurrences(of: "⏎", with: "\n"); let err = AX.set(el, kAXSelectedTextAttribute, s as CFString)
        out("set AXSelectedText(len=\(s.utf16.count)): \(err.name); selection now \(AX.describe(AX.attr(el, kAXSelectedTextRangeAttribute), showText: false))")
    }

    // MARK: Menus

    static func modsString(_ m: Int?) -> String {
        guard let m else { return "" }
        var s = ""
        if m & 4 != 0 { s += "⌃" }
        if m & 2 != 0 { s += "⌥" }
        if m & 1 != 0 { s += "⇧" }
        if m & 8 == 0 { s += "⌘" }
        return s
    }

    static func walkMenus(_ visit: ([String], AXUIElement) -> Void) {
        guard let app = notesElement(), let bar = AX.element(app, kAXMenuBarAttribute) else {
            out("! no menu bar"); return
        }
        func walk(_ el: AXUIElement, _ path: [String]) {
            for (i, child) in AX.children(el).enumerated() {
                let role = AX.string(child, kAXRoleAttribute) ?? "?"
                if role == kAXMenuRole as String {
                    walk(child, path)
                } else {
                    let title = AX.string(child, kAXTitleAttribute) ?? ""
                    let p = path + ["\(i):\(title)"]
                    visit(p, child)
                    walk(child, p)
                }
            }
        }
        walk(bar, [])
    }

    static func menus(filter: String?) {
        walkMenus { path, item in
            if let filter, !(path.first?.localizedCaseInsensitiveContains(filter) ?? false) { return }
            let title = AX.string(item, kAXTitleAttribute) ?? ""
            let ch = AX.string(item, kAXMenuItemCmdCharAttribute)
            let mods = AX.int(item, kAXMenuItemCmdModifiersAttribute)
            let vk = AX.int(item, kAXMenuItemCmdVirtualKeyAttribute)
            let glyph = AX.int(item, kAXMenuItemCmdGlyphAttribute)
            let enabled = (AX.attr(item, kAXEnabledAttribute) as? Bool) ?? false
            let ident = AX.string(item, kAXIdentifierAttribute)
            let mark = AX.string(item, kAXMenuItemMarkCharAttribute)
            var sc = ""
            if let ch, !ch.isEmpty { sc = modsString(mods) + ch }
            else if let vk, vk != 0 || glyph != nil { sc = modsString(mods) + "vk\(vk)/g\(glyph ?? 0)" }
            let indent = String(repeating: "  ", count: path.count - 1)
            if title.isEmpty && sc.isEmpty { return } // separators
            out("\(indent)\(path.last!)  \(sc.isEmpty ? "" : "[\(sc)]")\(enabled ? "" : " (disabled)")\(ident.map { " id=\($0)" } ?? "")\(mark.map { " mark=\($0)" } ?? "")")
        }
    }

    static func findMenuItem(char: String, mods: Int) -> (AXUIElement, String)? {
        var found: (AXUIElement, String)?
        walkMenus { path, item in
            guard found == nil else { return }
            if AX.string(item, kAXMenuItemCmdCharAttribute)?.lowercased() == char.lowercased(),
               AX.int(item, kAXMenuItemCmdModifiersAttribute) == mods {
                found = (item, path.joined(separator: " > "))
            }
        }
        return found
    }

    static func pressKey(_ char: String, _ mods: Int) {
        guard let (item, path) = findMenuItem(char: char, mods: mods) else {
            out("! no menu item with \(modsString(mods))\(char)"); return
        }
        let s = CACurrentMediaTime()
        let err = AX.press(item)
        out(String(format: "AXPress %@ (%@): %@ in %.1f ms", path, modsString(mods) + char, err.name, (CACurrentMediaTime() - s) * 1000))
    }

    static func pressPath(_ indices: [Int]) {
        var target: (AXUIElement, String)?
        walkMenus { path, item in
            let idx = path.compactMap { Int($0.split(separator: ":").first ?? "") }
            if idx == indices { target = (item, path.joined(separator: " > ")) }
        }
        guard let (item, path) = target else { out("! no item at \(indices)"); return }
        let err = AX.press(item)
        out("AXPress \(path): \(err.name)")
    }

    // MARK: Context menu

    static func contextMenu(pressIndex: Int?) {
        guard let el = focused(), let app = notesElement() else { return }
        let s = CACurrentMediaTime()
        let err = AX.press(el, kAXShowMenuAction)
        out(String(format: "AXShowMenu: %@ in %.1f ms", err.name, (CACurrentMediaTime() - s) * 1000))
        pump(0.4)
        // The open context menu shows up as an AXMenu child of the app (or the element).
        var menu: AXUIElement?
        for c in AX.children(app) + AX.children(el) where AX.string(c, kAXRoleAttribute) == kAXMenuRole as String {
            menu = c
        }
        guard let menu else { out("! context menu not found among children"); return }
        let items = AX.children(menu)
        for (i, item) in items.enumerated() {
            let title = AX.string(item, kAXTitleAttribute) ?? ""
            if title.isEmpty { continue }
            let ident = AX.string(item, kAXIdentifierAttribute)
            let sub = AX.children(item).first.map { AX.children($0).compactMap { AX.string($0, kAXTitleAttribute) }.filter { !$0.isEmpty } } ?? []
            out("  \(i): \(title)\(ident.map { " id=\($0)" } ?? "")\(sub.isEmpty ? "" : " ▸ \(sub.joined(separator: " | "))")")
        }
        if let pressIndex, pressIndex < items.count {
            out("AXPress context item \(pressIndex): \(AX.press(items[pressIndex]).name)")
        } else {
            out("AXCancel menu: \(AX.press(menu, kAXCancelAction).name)")
        }
    }

    // MARK: Trigger detection

    static func observe(_ seconds: Double) {
        guard let app = notesApp(), let appEl = notesElement() else { return }
        var obs: AXObserver?
        let cb: AXObserverCallbackWithInfo = { _, element, notification, info, _ in
            MainActor.assumeIsolated {
                Spike.handleNotification(element, notification as String, info as NSDictionary)
            }
        }
        let err = AXObserverCreateWithInfoCallback(app.processIdentifier, cb, &obs)
        guard err == .success, let obs else { out("! AXObserverCreate: \(err.name)"); return }
        observer = obs
        for n in [kAXValueChangedNotification, kAXSelectedTextChangedNotification, kAXFocusedUIElementChangedNotification] {
            out("register \(n) on app: \(AXObserverAddNotification(obs, appEl, n as CFString, nil).name)")
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        out("observing for \(seconds)s …")
        pump(seconds)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
    }

    static func describeInfo(_ info: NSDictionary) -> String {
        guard info.count > 0 else { return "" }
        var parts: [String] = []
        for (k, v) in info {
            let key = "\(k)"
            if let arr = v as? [NSDictionary] {
                let inner = arr.map { d in
                    d.map { (k2, v2) -> String in
                        let s = "\(v2)"
                        let shown = (showText || "\(k2)" != "AXTextChangeValue") ? s : "len=\(s.utf16.count)"
                        return "\(k2)=\(shown.prefix(60))"
                    }.sorted().joined(separator: ",")
                }
                parts.append("\(key)=[\(inner.joined(separator: "; "))]")
            } else if let d = v as? NSDictionary {
                parts.append("\(key)={\(d.allKeys.map { "\($0)" }.sorted().joined(separator: ","))}")
            } else {
                let s = "\(v)".replacingOccurrences(of: "\n", with: " ")
                parts.append("\(key)=\(s.prefix(80))")
            }
        }
        return " info{" + parts.sorted().joined(separator: " ") + "}"
    }

    static func handleNotification(_ element: AXUIElement, _ name: String, _ info: NSDictionary) {
        let role = AX.string(element, kAXRoleAttribute) ?? "?"
        var extra = ""
        if role == kAXTextAreaRole as String {
            let s = CACurrentMediaTime()
            let sel = AX.range(AX.attr(element, kAXSelectedTextRangeAttribute))
            var lineText = ""
            if let sel, let lfi = AX.param(element, kAXLineForIndexParameterizedAttribute, sel.location as CFNumber).1 as? NSNumber,
               let lr = AX.range(AX.param(element, kAXRangeForLineParameterizedAttribute, lfi).1),
               let str = AX.param(element, kAXStringForRangeParameterizedAttribute, AX.rangeValue(lr.location, lr.length)).1 as? String {
                lineText = showText ? " line=\"\(str.replacingOccurrences(of: "\n", with: "⏎"))\"" : " lineLen=\(str.utf16.count)"
            }
            extra = String(format: " sel=%@%@ (read %.2f ms)", sel.map { "(\($0.location),\($0.length))" } ?? "nil", lineText, (CACurrentMediaTime() - s) * 1000)
        }
        out("\(ms()) \(name) <\(role)>\(extra)\(describeInfo(info))")
    }

    static func eventTap(_ seconds: Double) {
        out("CGPreflightListenEventAccess before: \(CGPreflightListenEventAccess())")
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let cb: CGEventTapCallBack = { _, type, event, _ in
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            MainActor.assumeIsolated { out("\(ms()) tap keyDown type=\(type.rawValue) keycode=\(code)") }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: cb, userInfo: nil) else {
            out("! CGEvent.tapCreate(listenOnly) returned nil"); return
        }
        tap = port
        let src = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        out("tap created; listening for \(seconds)s …")
        pump(seconds)
    }

    // MARK: Conversion prototypes

    static var settle = 0.05
    static var resetTyping = false
    static var resetDelay = 0.0
    static var readMarkBeforeReset = false
    static var resetViaKey = false
    static var resetViaPid = false

    /// Current line (range + text up to the caret).
    static func currentLine(_ el: AXUIElement) -> (start: Int, text: String, caret: Int)? {
        guard let sel = AX.range(AX.attr(el, kAXSelectedTextRangeAttribute)),
              let lfi = AX.param(el, kAXLineForIndexParameterizedAttribute, sel.location as CFNumber).1 as? NSNumber,
              let lr = AX.range(AX.param(el, kAXRangeForLineParameterizedAttribute, lfi).1) else { return nil }
        let len = sel.location - lr.location
        guard len >= 0, let s = AX.param(el, kAXStringForRangeParameterizedAttribute, AX.rangeValue(lr.location, len)).1 as? String else { return nil }
        return (lr.location, s, sel.location)
    }

    static func pressMenu(char: String?, mods: Int, path: [Int]?) {
        if let char { pressKey(char, mods) } else if let path { pressPath(path) }
    }

    /// Deletes `prefixLen` characters at the start of the current line, then presses the item.
    static func convertBlock(prefixLen: Int, char: String?, mods: Int, path: [Int]? = nil) {
        guard let el = focused(), let line = currentLine(el) else { return }
        let s = CACurrentMediaTime()
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(line.start, prefixLen))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        pump(settle)
        pressMenu(char: char, mods: mods, path: path)
        out(String(format: "block conversion took %.1f ms (settle %.0f ms)", (CACurrentMediaTime() - s) * 1000, settle * 1000))
    }

    /// Block conversion without fixed sleeps: delete the prefix, press, then poll the
    /// paragraph's attributes until the style change is visible.
    static func convertBlock2(prefixLen: Int, char: String?, mods: Int, path: [Int]? = nil) {
        guard let el = focused(), let line = currentLine(el) else { return }
        var item: AXUIElement?
        if let char { item = findMenuItem(char: char, mods: mods)?.0 }
        else if let path { walkMenus { p, e in if p.compactMap({ Int($0.split(separator: ":").first ?? "") }) == path { item = e } } }
        guard let item else { out("! item not found"); return }
        let s = CACurrentMediaTime()
        func signature() -> String {
            let n = AX.int(el, kAXNumberOfCharactersAttribute) ?? 0
            let len = min(max(line.text.utf16.count - prefixLen, 1), max(n - line.start, 0))
            return (AX.param(el, kAXAttributedStringForRangeParameterizedAttribute, AX.rangeValue(line.start, len)).1 as? NSAttributedString).map { "\($0)" } ?? ""
        }
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(line.start, prefixLen))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        let before = signature()
        _ = AX.press(item)
        let w = CACurrentMediaTime()
        while signature() == before && CACurrentMediaTime() - w < 0.5 { pump(0.002) }
        out(String(format: "block2: style %@ after %.1f ms, total %.1f ms", signature() == before ? "TIMEOUT" : "changed", (CACurrentMediaTime() - w) * 1000, (CACurrentMediaTime() - s) * 1000))
    }

    /// For a line ending in `marker text marker` at the caret: remove both markers,
    /// format the inner text, put the caret after it.
    static func convertInline(marker: String, char: String?, mods: Int, path: [Int]? = nil) {
        guard let el = focused(), let line = currentLine(el) else { return }
        let u = Array(line.text.utf16), m = Array(marker.utf16)
        guard u.count >= 2 * m.count + 1, Array(u.suffix(m.count)) == m else { out("! no closing marker"); return }
        let closeAt = u.count - m.count
        var openAt: Int?
        var i = closeAt - m.count - 1
        while i >= 0 { if Array(u[i..<(i + m.count)]) == m { openAt = i; break }; i -= 1 }
        guard let openAt else { out("! no opening marker"); return }
        let innerLen = closeAt - openAt - m.count
        let s = CACurrentMediaTime()
        // Delete closing marker first so the opening offset stays valid.
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(line.start + closeAt, m.count))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(line.start + openAt, m.count))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(line.start + openAt, innerLen))
        // Resolve the menu item once; its check mark reflects the current selection /
        // typing attributes, so it doubles as the "has the press landed yet?" signal.
        var item: AXUIElement?
        if let char { item = findMenuItem(char: char, mods: mods)?.0 }
        else if let path {
            walkMenus { p, e in if p.compactMap({ Int($0.split(separator: ":").first ?? "") }) == path { item = e } }
        }
        guard let item else { out("! menu item not found"); return }
        func marked() -> Bool { (AX.string(item, kAXMenuItemMarkCharAttribute) ?? "").isEmpty == false }
        func waitFor(_ label: String, _ cond: () -> Bool) {
            let w = CACurrentMediaTime()
            while !cond() && CACurrentMediaTime() - w < 0.5 { pump(0.005) }
            out(String(format: "  %@: %@ after %.0f ms", label, cond() ? "ok" : "TIMEOUT", (CACurrentMediaTime() - w) * 1000))
        }
        waitFor("selection plain (mark off)") { !marked() }
        _ = AX.press(item)
        waitFor("selection formatted (mark on)") { marked() }
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(line.start + openAt + innerLen, 0))
        if resetTyping {
            waitFor("caret inherits format (mark on)") { marked() }
            _ = AX.press(item)
            waitFor("typing attrs reset (mark off)") { !marked() }
        }
        out(String(format: "inline conversion took %.1f ms", (CACurrentMediaTime() - s) * 1000))
    }

    /// Variant: delete the opening marker, format the inner text (waiting until the
    /// attributed string actually changes), then delete the closing marker last so the
    /// typing attributes come from the (plain) deleted marker instead of the formatted text.
    static func convertInline2(marker: String, char: String?, mods: Int, path: [Int]? = nil) {
        guard let el = focused(), let line = currentLine(el) else { return }
        let u = Array(line.text.utf16), m = Array(marker.utf16)
        guard u.count >= 2 * m.count + 1, Array(u.suffix(m.count)) == m else { out("! no closing marker"); return }
        let closeAt = u.count - m.count
        var openAt: Int?
        var i = closeAt - m.count - 1
        while i >= 0 { if Array(u[i..<(i + m.count)]) == m { openAt = i; break }; i -= 1 }
        guard let openAt else { out("! no opening marker"); return }
        let innerLen = closeAt - openAt - m.count
        var item: AXUIElement?
        if let char { item = findMenuItem(char: char, mods: mods)?.0 }
        else if let path {
            walkMenus { p, e in if p.compactMap({ Int($0.split(separator: ":").first ?? "") }) == path { item = e } }
        }
        guard let item else { out("! menu item not found"); return }
        let s = CACurrentMediaTime()
        let innerStart = line.start + openAt
        func signature() -> String {
            let a = AX.param(el, kAXAttributedStringForRangeParameterizedAttribute, AX.rangeValue(innerStart, innerLen)).1 as? NSAttributedString
            return a.map { "\($0)" } ?? ""
        }
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(innerStart, m.count))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(innerStart, innerLen))
        let before = signature()
        _ = AX.press(item)
        let w = CACurrentMediaTime()
        while signature() == before && CACurrentMediaTime() - w < 0.5 { pump(0.002) }
        out(String(format: "  format applied: %@ after %.1f ms", signature() == before ? "TIMEOUT" : "ok", (CACurrentMediaTime() - w) * 1000))
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(innerStart + innerLen, m.count))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        if resetTyping {
            // Caret now sits after the formatted run; toggle the typing attribute off.
            // The press is queued in Notes' main loop and runs before the next keystroke.
            pump(resetDelay)
            _ = AX.press(item)
        }
        out(String(format: "inline2 conversion took %.1f ms", (CACurrentMediaTime() - s) * 1000))
    }

    /// Variant 3: delete both markers, format (verified via attributed string), caret to the
    /// end of the run, wait `resetDelay`, toggle again for the typing attributes.
    static func convertInline3(marker: String, char: String) {
        guard let el = focused(), let line = currentLine(el) else { return }
        let u = Array(line.text.utf16), m = Array(marker.utf16)
        guard u.count >= 2 * m.count + 1, Array(u.suffix(m.count)) == m else { out("! no closing marker"); return }
        let closeAt = u.count - m.count
        var openAt: Int?
        var i = closeAt - m.count - 1
        while i >= 0 { if Array(u[i..<(i + m.count)]) == m { openAt = i; break }; i -= 1 }
        guard let openAt, let item = findMenuItem(char: char, mods: 0)?.0 else { out("! no opening marker / item"); return }
        let innerLen = closeAt - openAt - m.count
        let innerStart = line.start + openAt
        let s = CACurrentMediaTime()
        func signature() -> String {
            (AX.param(el, kAXAttributedStringForRangeParameterizedAttribute, AX.rangeValue(innerStart, innerLen)).1 as? NSAttributedString).map { "\($0)" } ?? ""
        }
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(line.start + closeAt, m.count))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(innerStart, m.count))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(innerStart, innerLen))
        let before = signature()
        _ = AX.press(item)
        let w = CACurrentMediaTime()
        while signature() == before && CACurrentMediaTime() - w < 0.5 { pump(0.002) }
        out(String(format: "  format applied: %@ after %.1f ms", signature() == before ? "TIMEOUT" : "ok", (CACurrentMediaTime() - w) * 1000))
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(innerStart + innerLen, 0))
        if readMarkBeforeReset {
            let w2 = CACurrentMediaTime()
            var reads = 0
            while (AX.string(item, kAXMenuItemMarkCharAttribute) ?? "").isEmpty && CACurrentMediaTime() - w2 < 0.6 { reads += 1; pump(0.002) }
            out(String(format: "  mark on after %.1f ms (%d reads)", (CACurrentMediaTime() - w2) * 1000, reads))
        }
        pump(resetDelay)
        if resetViaKey {
            key("cmd+\(char)", hid: !resetViaPid)
        } else {
            _ = AX.press(item)
        }
        out(String(format: "inline3 conversion took %.1f ms", (CACurrentMediaTime() - s) * 1000))
    }

    /// Variant 4: no polling. Delete markers, select inner text, AXPress, then post → to the
    /// Notes process to collapse the selection at the end, then reset (`press` = AXPress again,
    /// `keyb`/`keyi` = ⌘B/⌘I posted to the pid, `none`). Tests whether pid-posted keys run
    /// after the AXPress action.
    static func convertInline4(marker: String, reset: String, path: [Int]) {
        guard let el = focused(), let line = currentLine(el) else { return }
        let u = Array(line.text.utf16), m = Array(marker.utf16)
        guard u.count >= 2 * m.count + 1, Array(u.suffix(m.count)) == m else { out("! no closing marker"); return }
        let closeAt = u.count - m.count
        var openAt: Int?
        var i = closeAt - m.count - 1
        while i >= 0 { if Array(u[i..<(i + m.count)]) == m { openAt = i; break }; i -= 1 }
        var item: AXUIElement?
        walkMenus { p, e in if p.compactMap({ Int($0.split(separator: ":").first ?? "") }) == path { item = e } }
        guard let openAt, let item else { out("! no opening marker / item"); return }
        let innerLen = closeAt - openAt - m.count
        let innerStart = line.start + openAt
        let s = CACurrentMediaTime()
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(line.start + closeAt, m.count))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(innerStart, m.count))
        _ = AX.set(el, kAXSelectedTextAttribute, "" as CFString)
        _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(innerStart, innerLen))
        _ = AX.press(item)
        let saved = typeDelay; typeDelay = 0
        key("right", hid: false)
        switch reset {
        case "press": _ = AX.press(item)
        case "pollpress":
            // Wait until → has collapsed the selection (so the format press already ran), then toggle.
            let w = CACurrentMediaTime(); var n = 0
            while (AX.range(AX.attr(el, kAXSelectedTextRangeAttribute))?.length ?? 1) != 0 && CACurrentMediaTime() - w < 0.3 { n += 1; usleep(300) }
            out(String(format: "  collapsed after %.1f ms (%d polls)", (CACurrentMediaTime() - w) * 1000, n))
            _ = AX.press(item)
        case "markpress":
            let w = CACurrentMediaTime(); var n = 0
            while (AX.range(AX.attr(el, kAXSelectedTextRangeAttribute))?.length ?? 1) != 0 && CACurrentMediaTime() - w < 0.3 { usleep(300) }
            while (AX.string(item, kAXMenuItemMarkCharAttribute) ?? "").isEmpty && CACurrentMediaTime() - w < 0.5 { n += 1; usleep(1000) }
            out(String(format: "  mark on after %.1f ms (%d polls)", (CACurrentMediaTime() - w) * 1000, n))
            _ = AX.press(item)
            let w2 = CACurrentMediaTime()
            while !(AX.string(item, kAXMenuItemMarkCharAttribute) ?? "").isEmpty && CACurrentMediaTime() - w2 < 0.5 { usleep(1000) }
            out(String(format: "  mark off after %.1f ms", (CACurrentMediaTime() - w2) * 1000))
        case "keyb": key("cmd+b", hid: false)
        case "keyi": key("cmd+i", hid: false)
        default: break
        }
        typeDelay = saved
        out(String(format: "inline4 conversion took %.1f ms", (CACurrentMediaTime() - s) * 1000))
    }

    // MARK: Pasteboard (Paste as Markdown test)

    static func pasteMarkdown(file: String) {
        guard let md = try? String(contentsOfFile: file, encoding: .utf8) else { out("! cannot read \(file)"); return }
        let pb = NSPasteboard.general
        // Full backup: every item, every type.
        let backup: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        let changeBefore = pb.changeCount
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(md, forType: .string)
        item.setString(md, forType: NSPasteboard.PasteboardType("net.daringfireball.markdown"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pb.writeObjects([item])
        // Find "Paste as Markdown": the item right after "Paste and Match Style" family —
        // for the spike, by title in the current language list we dumped.
        var target: AXUIElement?
        walkMenus { path, el in
            if target == nil, let t = AX.string(el, kAXTitleAttribute), t == "Als Markdown einsetzen" || t == "Paste as Markdown" { target = el }
        }
        if let target { out("AXPress Paste as Markdown: \(AX.press(target).name)") } else { out("! Paste as Markdown not found") }
        pump(0.5)
        pb.clearContents()
        let restored = backup.map { pairs -> NSPasteboardItem in
            let it = NSPasteboardItem()
            for (t, d) in pairs { it.setData(d, forType: t) }
            return it
        }
        if !restored.isEmpty { pb.writeObjects(restored) }
        out("pasteboard restored: \(backup.count) item(s), types/item=\(backup.map(\.count)), changeCount \(changeBefore)→\(pb.changeCount)")
    }

    /// Paste as Markdown with timing: waits until the note's length changes and is stable,
    /// then restores the pasteboard; reports caret, pasted length and where sentinels ended up.
    static func pasteMarkdown2(file: String) {
        guard let md = try? String(contentsOfFile: file, encoding: .utf8), let el = focused() else { out("! cannot read \(file)"); return }
        let pb = NSPasteboard.general
        let backup: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        let lenBefore = AX.int(el, kAXNumberOfCharactersAttribute) ?? 0
        let selBefore = AX.range(AX.attr(el, kAXSelectedTextRangeAttribute))
        let t0 = CACurrentMediaTime()
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(md, forType: .string)
        item.setString(md, forType: NSPasteboard.PasteboardType("net.daringfireball.markdown"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pb.writeObjects([item])
        var target: AXUIElement?
        walkMenus { _, e in
            if target == nil, let t = AX.string(e, kAXTitleAttribute), t == "Als Markdown einsetzen" || t == "Paste as Markdown" { target = e }
        }
        guard let target else { out("! not found"); return }
        let t1 = CACurrentMediaTime()
        _ = AX.press(target)
        var len = lenBefore
        while len == lenBefore && CACurrentMediaTime() - t1 < 1 { usleep(500); len = AX.int(el, kAXNumberOfCharactersAttribute) ?? 0 }
        let t2 = CACurrentMediaTime()
        // stable?
        usleep(30000)
        let lenLater = AX.int(el, kAXNumberOfCharactersAttribute) ?? 0
        pb.clearContents()
        let restored = backup.map { pairs -> NSPasteboardItem in
            let it = NSPasteboardItem(); for (t, d) in pairs { it.setData(d, forType: t) }; return it
        }
        if !restored.isEmpty { pb.writeObjects(restored) }
        let sel = AX.range(AX.attr(el, kAXSelectedTextRangeAttribute))
        out(String(format: "menu lookup %.1f ms, paste landed after %.1f ms; len %d → %d (later %d); sel before %@ after %@",
                   (t1 - t0) * 1000, (t2 - t1) * 1000, lenBefore, len, lenLater, "\(selBefore.map { "\($0.location),\($0.length)" } ?? "-")", "\(sel.map { "\($0.location),\($0.length)" } ?? "-")"))
        if let start = selBefore?.location {
            let pasted = (AX.param(el, kAXStringForRangeParameterizedAttribute, AX.rangeValue(start, lenLater - lenBefore)).1 as? String) ?? ""
            for (name, sentinel) in [("U+E000", "\u{E000}"), ("U+2063", "\u{2063}"), ("literal", "{{cursor}}")] {
                if let r = pasted.range(of: sentinel) { out("  sentinel \(name) at +\(pasted.utf16.distance(from: pasted.startIndex, to: r.lowerBound))") }
                else { out("  sentinel \(name) missing") }
            }
            out("  pasted: \(pasted.replacingOccurrences(of: "\n", with: "⏎").unicodeScalars.map { $0.value > 0x7F && $0.value < 0x3000 || $0.value >= 0xE000 && $0.value < 0xF900 ? "<U+\(String($0.value, radix: 16, uppercase: true))>" : String($0) }.joined())")
        }
    }

    static func dumpLines(from: Int, count: Int) {
        guard let el = focused() else { return }
        for ln in from..<(from + count) {
            guard let r = AX.range(AX.param(el, kAXRangeForLineParameterizedAttribute, ln as CFNumber).1), r.length > 0 else { continue }
            let text = (AX.param(el, kAXStringForRangeParameterizedAttribute, AX.rangeValue(r.location, r.length)).1 as? String) ?? ""
            var styles: [String] = []
            if let a = AX.param(el, kAXAttributedStringForRangeParameterizedAttribute, AX.rangeValue(r.location, r.length)).1 as? NSAttributedString {
                a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { attrs, range, _ in
                    var d = "\(attrs[NSAttributedString.Key("AXStyleName")] ?? "-")"
                    if let f = attrs[NSAttributedString.Key("AXFont")] as? [String: Any] { d += "/\(f["AXFontName"] ?? "")" }
                    for k in ["AXStrikethrough", "AXUnderline", "AXLink", "AXListItemPrefix", "AXListItemLevel", "AXBlockQuoteLevel"] where attrs[NSAttributedString.Key(k)] != nil {
                        d += " \(k)"
                    }
                    styles.append("[\(range.location),\(range.length)] \(d)")
                }
            }
            out("  L\(ln): \"\(text.replacingOccurrences(of: "\n", with: "⏎").prefix(60))\"  \(styles.joined(separator: " | "))")
        }
    }

    // MARK: Synthetic typing (test driver only)

    /// Posts key events. "pid" mode targets the Notes process directly (safe while the user
    /// works elsewhere); "hid" mode posts at the HID level so session event taps see them,
    /// and only runs while Notes is frontmost.
    static func post(code: CGKeyCode, text: String?, flags: CGEventFlags, hid: Bool) {
        guard let app = notesApp() else { return }
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            if let text {
                let u = Array(text.utf16)
                e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
            }
            if hid { e.post(tap: .cghidEventTap) } else { e.postToPid(app.processIdentifier) }
        }
        pump(typeDelay)
    }

    static var typeDelay = 0.03

    static func typeText(_ s: String, hid: Bool) {
        if hid && NSWorkspace.shared.frontmostApplication?.bundleIdentifier != notesBundleID {
            out("! hid typing refused: Notes is not frontmost"); return
        }
        for ch in s {
            switch ch {
            case " ": post(code: 49, text: " ", flags: [], hid: hid)
            case "⏎": post(code: 36, text: "\r", flags: [], hid: hid)
            case "⇥": post(code: 48, text: "\t", flags: [], hid: hid)
            default: post(code: 0, text: String(ch), flags: [], hid: hid)
            }
        }
        out("typed \(s.count) chars via \(hid ? "HID" : "pid")")
    }

    static func key(_ spec: String, hid: Bool) {
        // spec like "cmd+z", "return", "down", "escape"
        let parts = spec.lowercased().split(separator: "+").map(String.init)
        var flags: CGEventFlags = []
        for p in parts.dropLast() {
            switch p {
            case "cmd": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "opt", "alt": flags.insert(.maskAlternate)
            case "ctrl": flags.insert(.maskControl)
            default: break
            }
        }
        let codes: [String: CGKeyCode] = ["z": 16 /* QWERTZ */, "return": 36, "escape": 53, "down": 125, "up": 126, "space": 49, "delete": 51, "b": 11, "h": 4, "i": 34, "right": 124, "left": 123]
        guard let last = parts.last, let code = codes[last] else { out("! unknown key \(spec)"); return }
        post(code: code, text: nil, flags: flags, hid: hid)
        out("key \(spec)")
    }

    static func observeStart() {
        guard let app = notesApp(), let appEl = notesElement() else { return }
        var obs: AXObserver?
        let cb: AXObserverCallbackWithInfo = { _, element, notification, info, _ in
            MainActor.assumeIsolated {
                Spike.handleNotification(element, notification as String, info as NSDictionary)
            }
        }
        guard AXObserverCreateWithInfoCallback(app.processIdentifier, cb, &obs) == .success, let obs else { return }
        observer = obs
        for n in [kAXValueChangedNotification, kAXSelectedTextChangedNotification] {
            _ = AXObserverAddNotification(obs, appEl, n as CFString, nil)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        out("observer started")
    }

    static func tapStart() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let cb: CGEventTapCallBack = { _, type, event, _ in
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            MainActor.assumeIsolated { out("\(ms()) tap keyDown keycode=\(code)") }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: cb, userInfo: nil) else {
            out("! tapCreate failed"); return
        }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        out("tap started")
    }

    static func activateNotes() {
        notesApp()?.activate()
        pump(0.5)
        out("frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
    }

    // MARK: Picker panel

    static func panel(_ seconds: Double) {
        var origin = NSPoint(x: 400, y: 400)
        if let el = focused(), let sel = AX.range(AX.attr(el, kAXSelectedTextRangeAttribute)),
           let r = AX.rect(AX.param(el, kAXBoundsForRangeParameterizedAttribute, AX.rangeValue(sel.location, 0)).1),
           let screen = NSScreen.screens.first {
            // AX uses top-left origin of the primary screen; Cocoa uses bottom-left.
            origin = NSPoint(x: r.minX, y: screen.frame.maxY - r.maxY - 130)
            out("caret bounds \(r) → panel origin \(origin)")
        }
        let p = KeyPanel(contentRect: NSRect(origin: origin, size: NSSize(width: 260, height: 120)),
                         styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                         backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.level = .floating
        p.hidesOnDeactivate = false
        let field = NSTextField(frame: NSRect(x: 10, y: 80, width: 240, height: 24))
        field.placeholderString = "type, ↑/↓, Return, Esc"
        p.contentView?.addSubview(field)
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            out("\(ms()) panel keyDown keycode=\(e.keyCode) chars=\(e.charactersIgnoringModifiers ?? "")")
            return e
        }
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(field)
        out("panel shown: isKey=\(p.isKeyWindow) NSApp.isActive=\(NSApp.isActive) frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
        let end = Date().addingTimeInterval(seconds)
        var lastReport = Date.distantPast
        while Date() < end {
            pump(0.1)
            if Date().timeIntervalSince(lastReport) > 2 {
                lastReport = Date()
                out("\(ms()) isKey=\(p.isKeyWindow) frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
            }
        }
        if let monitor { NSEvent.removeMonitor(monitor) }
        p.orderOut(nil)
        pump(0.3)
        out("panel closed; frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-") notes focused role=\(focused().flatMap { AX.string($0, kAXRoleAttribute) } ?? "nil")")
    }

    // MARK: Run loop

    static func pump(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let e = NSApp.nextEvent(matching: .any, until: min(end, Date().addingTimeInterval(0.05)), inMode: .default, dequeue: true) {
                NSApp.sendEvent(e)
            }
        }
    }

    // MARK: Dispatch

    static func run(_ args: [String]) {
        showText = args.contains("--text")
        let commands = args.filter { $0 != "--text" }.split(separator: "+").map(Array.init)
        for cmd in commands {
            guard let name = cmd.first else { continue }
            let a = Array(cmd.dropFirst())
            out("── \(name) \(a.joined(separator: " "))")
            switch name {
            case "status": status()
            case "prompt": prompt(withTargetKey: a.first == "target")
            case "focus": focus()
            case "line": line()
            case "select": select(Int(a[0])!, Int(a[1])!)
            case "settext": setSelectedText(a.joined(separator: " "))
            case "menus": menus(filter: a.first)
            case "press-key": pressKey(a[0], Int(a[1])!)
            case "press-path": pressPath(a.compactMap(Int.init))
            case "context-menu": contextMenu(pressIndex: a.first.flatMap(Int.init))
            case "observe": observe(Double(a.first ?? "15")!)
            case "tap": eventTap(Double(a.first ?? "15")!)
            case "panel": panel(Double(a.first ?? "10")!)
            case "wait": pump(Double(a.first ?? "0.2")!)
            case "type": typeText(a.joined(separator: " "), hid: false)
            case "type-hid": typeText(a.joined(separator: " "), hid: true)
            case "key": key(a[0], hid: false)
            case "key-hid": key(a[0], hid: true)
            case "observe-start": observeStart()
            case "settle": settle = Double(a[0])!
            case "speed": typeDelay = Double(a[0])!
            case "here":
                // Paragraph at the caret, one line, with styles.
                if let el = focused(), let sel = AX.range(AX.attr(el, kAXSelectedTextRangeAttribute)),
                   let ln = (AX.param(el, kAXLineForIndexParameterizedAttribute, sel.location as CFNumber).1 as? NSNumber)?.intValue {
                    dumpLines(from: ln, count: 1)
                }
            case "lastlines":
                // Dump the last N paragraphs with their styles (works across attachments).
                if let el = focused(), let n = AX.int(el, kAXNumberOfCharactersAttribute),
                   let last = (AX.param(el, kAXLineForIndexParameterizedAttribute, max(0, n - 1) as CFNumber).1 as? NSNumber)?.intValue {
                    dumpLines(from: max(0, last - Int(a[0])! + 1), count: Int(a[0])!)
                }
            case "reset-typing": resetTyping = a.first == "1"; if a.count > 1 { resetDelay = Double(a[1])! }
            // block <prefixLen> <char> <mods>   |  block-path <prefixLen> i j [k]
            case "block": convertBlock(prefixLen: Int(a[0])!, char: a[1], mods: Int(a[2])!)
            case "block2": convertBlock2(prefixLen: Int(a[0])!, char: a[1], mods: Int(a[2])!)
            case "block-path": convertBlock(prefixLen: Int(a[0])!, char: nil, mods: 0, path: a.dropFirst().compactMap(Int.init))
            // inline <marker> <char> <mods>     |  inline-path <marker> i j [k]
            case "inline": convertInline(marker: a[0], char: a[1], mods: Int(a[2])!)
            case "inline-path": convertInline(marker: a[0], char: nil, mods: 0, path: a.dropFirst().compactMap(Int.init))
            case "inline2": convertInline2(marker: a[0], char: a[1], mods: Int(a[2])!)
            case "inline2-path": convertInline2(marker: a[0], char: nil, mods: 0, path: a.dropFirst().compactMap(Int.init))
            case "inline3": convertInline3(marker: a[0], char: a[1])
            case "inline4": convertInline4(marker: a[0], reset: a[1], path: a.dropFirst(2).compactMap(Int.init))
            case "read-mark": readMarkBeforeReset = a.first == "1"
            case "reset-key": resetViaKey = a.first == "1"; resetViaPid = a.count > 1 && a[1] == "pid"
            case "paste-md": pasteMarkdown(file: a[0])
            case "paste-md2": pasteMarkdown2(file: a[0])
            case "lines": dumpLines(from: Int(a[0])!, count: Int(a[1])!)
            case "replace":
                // replace <loc> <len> <text…>: try AXReplaceRangeWithText with a few parameter shapes.
                if let el = focused() {
                    let r = AX.rangeValue(Int(a[0])!, Int(a[1])!)
                    let text = a.dropFirst(2).joined(separator: " ")
                    let shapes: [(String, CFTypeRef)] = [
                        ("array[range,string]", [r, text as CFString] as CFArray),
                        ("dict{AXRange,AXReplacementString}", ["AXRange": r, "AXReplacementString": text] as CFDictionary),
                    ]
                    for (label, param) in shapes {
                        let selBefore = AX.describe(AX.attr(el, kAXSelectedTextRangeAttribute), showText: false)
                        let (err, v) = AX.param(el, "AXReplaceRangeWithText", param)
                        out("AXReplaceRangeWithText \(label): \(err.name) -> \(AX.describe(v, showText: true)); sel \(selBefore) -> \(AX.describe(AX.attr(el, kAXSelectedTextRangeAttribute), showText: false))")
                        if err == .success { break }
                    }
                }
            case "fill":
                let n = Int(a[0])!
                let text = (1...n).map { "Line \($0) lorem ipsum dolor sit amet, consectetur adipiscing elit." }.joined(separator: "\n")
                if let el = focused() {
                    let t = CACurrentMediaTime()
                    let err = AX.set(el, kAXSelectedTextAttribute, text as CFString)
                    out(String(format: "fill %d lines (%d chars): %@ in %.0f ms", n, text.utf16.count, err.name, (CACurrentMediaTime() - t) * 1000))
                }
            case "tail":
                // Last N UTF-16 units of the note with font/strike markers + undo menu title.
                if let el = focused(), let n = AX.int(el, kAXNumberOfCharactersAttribute) {
                    let k = min(n, Int(a.first ?? "40")!)
                    if let at = AX.param(el, kAXAttributedStringForRangeParameterizedAttribute, AX.rangeValue(n - k, k)).1 as? NSAttributedString {
                        var desc = ""
                        at.enumerateAttributes(in: NSRange(location: 0, length: at.length)) { attrs, r, _ in
                            let t = (at.string as NSString).substring(with: r).replacingOccurrences(of: "\n", with: "⏎")
                            let f = ((attrs[NSAttributedString.Key("AXFont")] as? [String: Any])?["AXFontName"] as? String) ?? ""
                            let tag = f.contains("Emphasized") ? "B" : (f.contains("Italic") ? "I" : "")
                            let st = (attrs[NSAttributedString.Key("AXStyleName")] as? String).map { $0.prefix(4) } ?? ""
                            desc += "[\(t)|\(st)\(tag.isEmpty ? "" : "/" + tag)]"
                        }
                        out("  tail: \(desc)")
                    }
                }
                walkMenus { p, e in if p.count == 2 && p[0].hasPrefix("3:") && p[1].hasPrefix("0:") { out("  undo item: \(AX.string(e, kAXTitleAttribute) ?? "")") } }
            case "tap-start": tapStart()
            case "dump-app":
                // Texts in the windows of another app (by bundle id), e.g. pilcrow's own UI.
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: a[0]).first {
                    let root = AXUIElementCreateApplication(app.processIdentifier)
                    func walk(_ e: AXUIElement, _ depth: Int) {
                        guard depth < 14 else { return }
                        let role = AX.string(e, kAXRoleAttribute) ?? "?"
                        let text = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute]
                            .compactMap { AX.string(e, $0) }.filter { !$0.isEmpty }.joined(separator: " | ")
                        if !text.isEmpty { out(String(repeating: "  ", count: depth) + "\(role): \(text)") }
                        for c in (AX.attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, depth + 1) }
                    }
                    for w in (AX.attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { walk(w, 0) }
                }
            case "activate": activateNotes()
            case "end":
                // Move the caret to the end of the note.
                if let el = focused(), let n = AX.int(el, kAXNumberOfCharactersAttribute) {
                    _ = AX.set(el, kAXSelectedTextRangeAttribute, AX.rangeValue(n, 0))
                    out("caret at \(n)")
                }
            default: out("! unknown command \(name)")
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let args = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-NS") && !$0.hasPrefix("-Apple") }
MainActor.assumeIsolated {
    Spike.run(args.isEmpty ? ["status"] : args)
}
out("── done")
exit(0)
