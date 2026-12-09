import Testing
@testable import MarkdownTriggerCore

private let detector = InlineTriggerDetector()

private func detect(_ text: String, start: Int = 0, inserted: Int = 1,
                    using d: InlineTriggerDetector = detector) -> InlineAction? {
    d.detect(TypingContext(textBeforeCaret: text, start: start), insertedLength: inserted)
}

/// The content as a string, for readable expectations.
private func content(_ text: String, _ a: InlineAction?, start: Int = 0) -> String? {
    guard let a else { return nil }
    let u = Array(text.utf16)
    return String(decoding: u[(a.content.location - start)..<(a.content.upperBound - start)], as: UTF16.self)
}

@Suite("Inline triggers")
struct InlineTriggerTests {
    @Test(arguments: [
        ("**word**", InlineTrigger.bold, "word"),
        ("__word__", .bold, "word"),
        ("*word*", .italic, "word"),
        ("_word_", .italic, "word"),
        ("~~word~~ ", .strikethrough, "word"),
        ("**two words**", .bold, "two words"),
        ("*a*", .italic, "a"),
    ])
    func basicPairs(text: String, trigger: InlineTrigger, inner: String) {
        let a = detect(text)
        #expect(a?.trigger == trigger)
        #expect(content(text, a) == inner)
    }

    @Test func rangesAreAbsolute() {
        let text = "Hello **bold**"
        let a = detect(text, start: 1000)
        #expect(a == InlineAction(trigger: .bold,
                                  opening: TextRange(location: 1006, length: 2),
                                  content: TextRange(location: 1008, length: 4),
                                  closing: TextRange(location: 1012, length: 2)))
        #expect(a?.fullRange == TextRange(location: 1006, length: 8))
        #expect(a?.contentAfterDeletion == TextRange(location: 1006, length: 4))
    }

    @Test func italicDoesNotFireHalfwayThroughBold() {
        #expect(detect("**bold*") == nil)
        #expect(detect("__bold_") == nil)
    }

    @Test func picksNearestOpening() {
        let text = "*a* and *b*"
        #expect(content(text, detect(text)) == "b")
    }

    @Test(arguments: [
        "word**",            // no opening delimiter
        "****",              // empty content
        "** word**",         // content starts with whitespace
        "**word **",         // content ends with whitespace
        "***word***",        // run longer than the delimiter
        "**word***",
        "snake_case_",       // intraword underscore
        "2*3*",              // intraword star
        "a**b**",            // opening preceded by a letter
        "\\**word**",        // escaped opening
        "**word\\**",        // escaped closing
        "**a ** b**",        // content contains the delimiter
        "_my_var_",          // content contains the delimiter
        "~~word~~",          // strikethrough waits for the next character
        "~~word~~a",         // … which must not be a letter
        "~~word~~~",
        "* item*",
    ])
    func doesNotFire(text: String) {
        #expect(detect(text) == nil)
    }

    @Test func doesNotCrossParagraphs() {
        #expect(detect("**open\nclose**") == nil)
        #expect(detect("_open\u{2029}close_") == nil)
        #expect(content("x\n**ok**", detect("x\n**ok**")) == "ok")
    }

    @Test func lineSeparatorStaysInParagraph() {
        let text = "**a\u{2028}b**"
        #expect(detect(text)?.trigger == .bold)
    }

    @Test(arguments: [" ", ".", ",", "!", "?", ")", ":", "\n", "\u{2029}"])
    func strikethroughFollowers(follower: String) {
        let text = "x ~~gone~~" + follower
        let a = detect(text)
        #expect(a?.trigger == .strikethrough)
        #expect(a?.closing == TextRange(location: 8, length: 2))
    }

    @Test func respectsEnabledSet() {
        let onlyBold = InlineTriggerDetector(enabled: [.bold])
        #expect(detect("*a*", using: onlyBold) == nil)
        #expect(detect("**a**", using: onlyBold)?.trigger == .bold)
        #expect(detect("**a**", using: InlineTriggerDetector(enabled: [])) == nil)
    }

    @Test func openingAfterPunctuationOrStart() {
        #expect(detect("(*a*")?.trigger == .italic)
        #expect(detect("\"**a**")?.trigger == .bold)
        #expect(detect("x **a**")?.trigger == .bold)
    }
}

@Suite("Inline: coalesced insertions")
struct InlineCoalescedTests {
    @Test func closingFollowedByTypedCharacters() {
        // "**" and " n" arrived in one change: the trigger still fires.
        let a = detect("**word** n", inserted: 4)
        #expect(a?.trigger == .bold)
        #expect(a?.closing == TextRange(location: 6, length: 2))
    }

    @Test func completingCharacterMustBeInserted() {
        // The closing delimiter was typed earlier; only " n" is new.
        #expect(detect("**word** n", inserted: 2) == nil)
    }

    @Test func strikethroughWithBurst() {
        let a = detect("~~w~~ a", inserted: 3)
        #expect(a?.trigger == .strikethrough)
        #expect(a?.closing == TextRange(location: 3, length: 2))
    }

    @Test func newParagraphInBurstDoesNotHideOpening() {
        #expect(detect("~~w~~\n", inserted: 3)?.trigger == .strikethrough)
    }
}

@Suite("Inline: UTF-16 offsets")
struct InlineUTF16Tests {
    @Test func emojiInsideContent() {
        let text = "😀 **a😀b**"
        let a = detect(text, start: 10)
        #expect(a?.opening == TextRange(location: 13, length: 2))
        #expect(a?.content == TextRange(location: 15, length: 4))
        #expect(content(text, a, start: 10) == "a😀b")
    }

    @Test func emojiBeforeOpening() {
        // An emoji is not a word character: emphasis right after it works.
        #expect(detect("😀*a*")?.trigger == .italic)
    }

    @Test func umlautsAreWordCharacters() {
        #expect(detect("Über_all_") == nil)
        #expect(detect("Grüße *ä*")?.trigger == .italic)
    }
}
