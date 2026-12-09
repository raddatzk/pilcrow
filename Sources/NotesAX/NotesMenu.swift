import ApplicationServices
import Foundation
import os

/// Notes menu commands pilcrow triggers.
public enum NotesCommand: String, CaseIterable, Sendable {
    case title, heading, subheading, body, monostyled, blockQuote, checklist
    case insertDivider, bold, italic, strikethrough, pasteAsMarkdown, newNote

    /// Keys of the item titles in `Notes.app/Contents/Resources/MainMenu.loctable`.
    /// They identify the item independently of the UI language.
    var localizationKeys: [String] {
        switch self {
        // Two keys carry this title; if both items exist, the shortcut picks Format › Title.
        case .title: ["oce-6a-cN8", "tsr-4S-Glu"]
        case .heading: ["5IP-Ek-bcg"]
        case .subheading: ["emP-7O-okD"]
        case .body: ["fII-oV-esn"]
        case .monostyled: ["REH-G2-7es"]
        case .blockQuote: ["SYb-re-FA1", "SYb-re-FAl"]
        case .checklist: ["0k5-yT-OP8"]
        case .insertDivider: ["7P7-t0-ivO"]
        case .bold: ["NM1-sI-BQl"]
        case .italic: ["W2n-hZ-JWD"]
        case .strikethrough: ["RYE-hr-XlQ"]
        case .pasteAsMarkdown: ["6Ta-KT-c2V"]
        case .newNote: ["Was-JA-tGl"]
        }
    }

    /// Shortcut measured on Notes 4.13 (macOS 27.2). Used to break ties between items with
    /// the same title and as a fallback when no title matches.
    var shortcut: MenuShortcut? {
        switch self {
        case .title: MenuShortcut("t", .shift)
        case .heading: MenuShortcut("h", .shift)
        case .subheading: MenuShortcut("j", .shift)
        case .body: MenuShortcut("b", .shift)
        case .monostyled: MenuShortcut("m", .shift)
        case .checklist: MenuShortcut("l", .shift)
        case .insertDivider: MenuShortcut("l", [])
        case .bold: MenuShortcut("b", [])
        case .italic: MenuShortcut("i", [])
        case .newNote: MenuShortcut("n", [])
        // Block quote's key depends on the keyboard layout (⌘´ on German, ⌘' on US);
        // strikethrough and paste-as-markdown have none.
        case .blockQuote, .strikethrough, .pasteAsMarkdown: nil
        }
    }

    /// English titles. US English comes from the base nib, which is not in the loctable.
    var englishTitles: Set<String> {
        switch self {
        case .title: ["Title"]
        case .heading: ["Heading"]
        case .subheading: ["Subheading"]
        case .body: ["Body"]
        case .monostyled: ["Monostyled"]
        case .blockQuote: ["Block Quote"]
        case .checklist: ["Checklist"]
        case .insertDivider: ["Insert Divider Line", "Insert Divider"]
        case .bold: ["Bold"]
        case .italic: ["Italic"]
        case .strikethrough: ["Strikethrough"]
        case .pasteAsMarkdown: ["Paste as Markdown"]
        case .newNote: ["New Note"]
        }
    }
}

/// `AXMenuItemCmdChar` + `AXMenuItemCmdModifiers` (⌘ is implied unless `.noCommand`).
public struct MenuShortcut: Equatable, Sendable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let shift = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let control = Modifiers(rawValue: 1 << 2)
        public static let noCommand = Modifiers(rawValue: 1 << 3)
    }

    public var character: String
    public var modifiers: Modifiers

    public init(_ character: String, _ modifiers: Modifiers) {
        self.character = character.lowercased()
        self.modifiers = modifiers
    }
}

/// Finds Notes menu items language-independently and presses them.
///
/// The menu tree is walked once (~60 ms) and cached. The cache must be invalidated when
/// Notes relaunches; `press` does that by itself when an item turns out to be stale.
@MainActor
public final class NotesMenu {
    private let app: AXElement
    private let titles: [NotesCommand: Set<String>]
    private var cache: [NotesCommand: AXElement]?
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "me.raddatz.pilcrow", category: "ax.menu")

    public init(app: AXElement, notesBundleURL: URL? = NotesApp.bundleURL) {
        self.app = app
        self.titles = Self.loadTitles(notesBundleURL: notesBundleURL)
    }

    public func invalidate() { cache = nil }

    /// Builds the cache now (~60–180 ms) so the first conversion doesn't pay for it.
    public func warmUp() {
        guard cache == nil else { return }
        cache = try? buildCache()
    }

    public func item(_ command: NotesCommand) throws -> AXElement {
        if cache == nil { cache = try buildCache() }
        guard let item = cache?[command] else { throw NotesAXError.menuItemNotFound(command.rawValue) }
        return item
    }

    /// Whether Notes currently enables the item (false while Notes is in the background).
    public func isEnabled(_ command: NotesCommand) -> Bool {
        (try? item(command))?.bool(kAXEnabledAttribute) ?? false
    }

    /// Presses the item. The action runs asynchronously in Notes' main loop, before events
    /// that are posted to Notes afterwards (see `Keystroke`).
    public func press(_ command: NotesCommand) throws {
        do {
            try item(command).perform(kAXPressAction)
        } catch NotesAXError.invalidElement {
            log.info("menu cache stale, rebuilding")
            cache = nil
            try item(command).perform(kAXPressAction)
        }
    }

    // MARK: Building the cache

    private struct Entry {
        let element: AXElement
        let title: String
        let shortcut: MenuShortcut?
    }

    private func buildCache() throws -> [NotesCommand: AXElement] {
        let start = ContinuousClock.now
        guard let bar = app.element(kAXMenuBarAttribute) else { throw NotesAXError.unsupported(kAXMenuBarAttribute) }
        var entries: [Entry] = []
        collect(bar, into: &entries, depth: 0)

        var result: [NotesCommand: AXElement] = [:]
        for command in NotesCommand.allCases {
            let names = (titles[command] ?? []).union(command.englishTitles)
            let byTitle = entries.filter { names.contains($0.title) }
            let chosen: Entry?
            if byTitle.count > 1 {
                chosen = byTitle.first { $0.shortcut == command.shortcut }
                    ?? byTitle.first { !($0.shortcut?.modifiers.contains(.option) ?? false) }
                    ?? byTitle.first
            } else if let only = byTitle.first {
                chosen = only
            } else if let sc = command.shortcut {
                chosen = entries.first { $0.shortcut == sc }
            } else {
                chosen = nil
            }
            if let chosen { result[command] = chosen.element } else { log.error("no menu item for \(command.rawValue, privacy: .public)") }
        }
        log.debug("menu cache: \(result.count)/\(NotesCommand.allCases.count) items from \(entries.count) entries in \(ContinuousClock.now - start, privacy: .public)")
        return result
    }

    private func collect(_ element: AXElement, into entries: inout [Entry], depth: Int) {
        guard depth < 6 else { return }
        for child in element.children {
            if child.role == (kAXMenuRole as String) {
                collect(child, into: &entries, depth: depth + 1)
                continue
            }
            let title = child.optionalString(kAXTitleAttribute) ?? ""
            var shortcut: MenuShortcut?
            if let ch = child.optionalString(kAXMenuItemCmdCharAttribute), !ch.isEmpty {
                shortcut = MenuShortcut(ch, .init(rawValue: child.optionalInt(kAXMenuItemCmdModifiersAttribute) ?? 0))
            }
            if !title.isEmpty { entries.append(Entry(element: child, title: title, shortcut: shortcut)) }
            collect(child, into: &entries, depth: depth + 1)
        }
    }

    // MARK: Localized titles

    /// All localized titles per command, read from Notes' own `MainMenu.loctable`
    /// (a property list: language → key → string).
    static func loadTitles(notesBundleURL: URL?) -> [NotesCommand: Set<String>] {
        guard let url = notesBundleURL?.appending(path: "Contents/Resources/MainMenu.loctable"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [:] }
        var result: [NotesCommand: Set<String>] = [:]
        for case let (language, table as [String: String]) in plist where language != "LocProvenance" {
            for command in NotesCommand.allCases {
                for key in command.localizationKeys {
                    if let title = table["\(key).title"] { result[command, default: []].insert(title) }
                }
            }
        }
        return result
    }
}
