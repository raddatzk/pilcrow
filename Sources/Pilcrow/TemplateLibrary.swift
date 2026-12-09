import Foundation
import os

/// Template files: Markdown files in `~/Library/Application Support/pilcrow/Templates`.
///
/// The file name without extension is the template's name in the picker. The folder is
/// read every time the picker opens, so added, renamed and edited files show up at once.
/// When the folder doesn't exist yet it is created with a few examples.
@MainActor
final class TemplateLibrary {
    struct Template: Hashable {
        let name: String
        let url: URL
    }

    let folder: URL
    private let log = Logger(subsystem: Log.subsystem, category: "templates")
    private static let extensions: Set<String> = ["md", "markdown", "txt"]

    init(folder: URL = TemplateLibrary.defaultFolder) {
        self.folder = folder
    }

    static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "pilcrow/Templates", directoryHint: .isDirectory)
    }

    /// All templates, unsorted (the matcher sorts).
    func templates() -> [Template] {
        ensureFolder()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { Self.extensions.contains($0.pathExtension.lowercased()) }
            .map { Template(name: $0.deletingPathExtension().lastPathComponent, url: $0) }
    }

    func content(of template: Template) -> String? {
        do {
            return try String(contentsOf: template.url, encoding: .utf8)
        } catch {
            log.error("cannot read template: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Creates the folder with example templates if it doesn't exist.
    func ensureFolder() {
        guard !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, text) in Self.examples {
                try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
            }
            log.info("created templates folder with \(Self.examples.count) examples")
        } catch {
            log.error("cannot create templates folder: \(String(describing: error), privacy: .public)")
        }
    }

    /// Examples. Avoid empty list items: a line with only `- ` under text reads as a
    /// Setext heading underline, and an empty `- [ ] ` stays text in Notes.
    private static let examples: [(String, String)] = [
        ("Meeting.md", """
        ## Meeting, {{date}}

        **Attendees:** {{cursor}}

        ### Agenda
        - Topic

        ### Action items
        - [ ] Task

        """),
        ("Daily note.md", """
        ## {{weekday}}, {{date}}

        - [ ] {{cursor}}

        ### Notes

        """),
        ("Quote from clipboard.md", """
        > {{clipboard}}

        {{cursor}}
        """),
    ]
}
