import AppKit

/// Temporarily puts Markdown on the general pasteboard and restores what was there.
enum PasteboardSwap {
    /// Saves every item with all its types, writes `markdown` (as plain text and as
    /// `net.daringfireball.markdown`, marked `org.nspasteboard.TransientType` so clipboard
    /// managers skip it), runs `body`, then puts the saved items back, unless something else
    /// wrote to the pasteboard meanwhile.
    ///
    /// Limits: items that only promise their data (e.g. file promises from some apps) are
    /// saved as whatever data they provide now; `changeCount` goes up by two.
    @MainActor
    static func withMarkdown<T>(_ markdown: String, _ body: () throws -> T) rethrows -> T {
        let pasteboard = NSPasteboard.general
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(markdown, forType: .string)
        item.setString(markdown, forType: NSPasteboard.PasteboardType("net.daringfireball.markdown"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
        let ours = pasteboard.changeCount

        defer {
            if pasteboard.changeCount == ours {
                pasteboard.clearContents()
                let items = saved.map { pairs -> NSPasteboardItem in
                    let restored = NSPasteboardItem()
                    for (type, data) in pairs { restored.setData(data, forType: type) }
                    return restored
                }
                if !items.isEmpty { pasteboard.writeObjects(items) }
            }
        }
        return try body()
    }
}
