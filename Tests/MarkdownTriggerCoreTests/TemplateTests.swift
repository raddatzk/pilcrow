import Foundation
import Testing
@testable import MarkdownTriggerCore

private func slash(_ text: String, start: Int = 0, inserted: Int = 1) -> Int? {
    SlashCommand.detect(TypingContext(textBeforeCaret: text, start: start), insertedLength: inserted)
}

@Suite("Slash command")
struct SlashCommandTests {
    @Test func opensAtDocumentStart() {
        #expect(slash("/") == 0)
    }

    @Test(arguments: ["Hello /", "Hello\n/", "Hello\t/", "x\u{2029}/", "\u{FFFC}/"])
    func opensAfterWhitespaceOrBreak(text: String) {
        #expect(slash(text, start: 50) == 50 + text.utf16Length - 1)
    }

    @Test(arguments: ["and/", "http://", "12/", "a)/"])
    func staysTextInsideWords(text: String) {
        #expect(slash(text) == nil)
    }

    @Test func needsParagraphStartWhenWindowHasNoContext() {
        // The window starts mid-document and "/" is its first unit: we cannot know what is
        // before it, so it doesn't open.
        #expect(slash("/", start: 10) == nil)
    }

    @Test func burstWithQuery() {
        #expect(slash("x /me", inserted: 3) == 2)
        #expect(slash("x /me", inserted: 2) == nil) // the slash was typed earlier
    }

    @Test func queryRules() {
        #expect(SlashCommand.query(fromTextAfterSlash: "") == "")
        #expect(SlashCommand.query(fromTextAfterSlash: "meet") == "meet")
        #expect(SlashCommand.query(fromTextAfterSlash: "Tägl") == "Tägl")
        #expect(SlashCommand.query(fromTextAfterSlash: "meet ") == nil)
        #expect(SlashCommand.query(fromTextAfterSlash: "a\nb") == nil)
        #expect(SlashCommand.query(fromTextAfterSlash: "a/b") == nil)
        #expect(SlashCommand.query(fromTextAfterSlash: String(repeating: "x", count: 41)) == nil)
    }
}

@Suite("Template matcher")
struct TemplateMatcherTests {
    let names = ["Meeting notes", "Daily", "Weekly review", "1:1 Meeting", "Tägliche Notiz", "Ideas"]

    @Test func emptyQueryListsAllAlphabetically() {
        #expect(TemplateMatcher.rank(names, query: "") == ["1:1 Meeting", "Daily", "Ideas", "Meeting notes", "Tägliche Notiz", "Weekly review"])
    }

    @Test func prefixBeforeWordBeforeSubstring() {
        #expect(TemplateMatcher.rank(names, query: "mee") == ["Meeting notes", "1:1 Meeting"])
        #expect(TemplateMatcher.rank(names, query: "ly") == ["Daily", "Weekly review"])
    }

    @Test func ignoresCaseAndDiacritics() {
        #expect(TemplateMatcher.rank(names, query: "TAG") == ["Tägliche Notiz"])
        #expect(TemplateMatcher.rank(names, query: "notiz") == ["Tägliche Notiz"])
    }

    @Test func noMatch() {
        #expect(TemplateMatcher.rank(names, query: "zzz").isEmpty)
    }
}

@Suite("Template renderer")
struct TemplateRendererTests {
    // 2026-12-09 14:05:00 UTC, a Wednesday.
    let renderer = TemplateRenderer(
        date: Date(timeIntervalSince1970: 1_796_825_100),
        clipboard: "copied",
        locale: Locale(identifier: "de_DE"),
        timeZone: TimeZone(identifier: "UTC")!)

    @Test func datesAndTimes() {
        #expect(renderer.render("{{date}} {{time}} | {{datetime}}") == "2026-12-09 14:05 | 2026-12-09 14:05")
        #expect(renderer.render("{{weekday}}") == "Mittwoch")
        #expect(renderer.render("{{date:d. MMMM yyyy}}") == "9. Dezember 2026")
    }

    @Test func clipboardAndCursor() {
        let marker = String(TemplateRenderer.cursorMarker)
        #expect(renderer.render("> {{clipboard}}") == "> copied")
        #expect(renderer.render("a {{cursor}} b {{cursor}} c") == "a \(marker) b  c")
        #expect(TemplateRenderer(clipboard: nil).render("[{{clipboard}}]") == "[]")
    }

    @Test func spacingAndCase() {
        #expect(renderer.render("{{ Date }}") == "2026-12-09")
    }

    @Test func unknownAndMalformedStay() {
        #expect(renderer.render("{{name}} {{date") == "{{name}} {{date")
        #expect(renderer.render("{{a\n}} {{date}}") == "{{a\n}} 2026-12-09")
        #expect(renderer.render("{{date:}}") == "{{date:}}")
        #expect(renderer.render("no placeholders") == "no placeholders")
    }
}
