import Testing
@testable import MarkdownTriggerCore

private let detector = BlockTriggerDetector()

private func detect(_ text: String, start: Int = 0, using d: BlockTriggerDetector = detector) -> BlockAction? {
    d.detect(TypingContext(textBeforeCaret: text, start: start))
}

@Suite("Space triggers")
struct SpaceTriggerTests {
    @Test(arguments: [
        ("# ", BlockTrigger.title),
        ("## ", .heading),
        ("### ", .subheading),
        ("> ", .blockQuote),
        ("[] ", .checklist),
        ("[ ] ", .checklist),
        ("- [ ] ", .checklist),
        ("* [ ] ", .checklist),
    ])
    func triggersAtDocumentStart(prefix: String, trigger: BlockTrigger) {
        let action = detect(prefix)
        #expect(action == BlockAction(trigger: trigger, deleteRange: TextRange(location: 0, length: prefix.utf16Length)))
    }

    @Test(arguments: ["# ", "## ", "> ", "[ ] "])
    func triggersAfterParagraphBreak(prefix: String) {
        let text = "Some earlier text\n" + prefix
        let action = detect(text, start: 100)
        #expect(action?.deleteRange == TextRange(location: 100 + 18, length: prefix.utf16Length))
    }

    @Test func styleIsDerivedFromTrigger() {
        #expect(detect("# ")?.style == .title)
        #expect(detect("## ")?.style == .heading)
        #expect(detect("### ")?.style == .subheading)
        #expect(detect("[ ] ")?.style == .checklist)
    }

    @Test(arguments: ["\r", "\u{2029}"])
    func otherParagraphSeparators(separator: String) {
        #expect(detect("x" + separator + "# ")?.trigger == .title)
    }

    @Test func softLineBreakIsNotAParagraphStart() {
        // Shift-Return inserts U+2028; "# " after it is mid-paragraph.
        #expect(detect("text\u{2028}# ") == nil)
    }

    @Test(arguments: ["a # ", " # ", "text ## ", "x> ", "a [ ] "])
    func notAtParagraphStart(text: String) {
        #expect(detect(text) == nil)
    }

    @Test(arguments: ["#### ", "##### ", "#tag ", "#  ", ">> ", "[x] ", "[  ] ", "- [x] ", "\\# ", "-[ ] "])
    func nonTriggers(text: String) {
        #expect(detect(text) == nil)
    }

    @Test func requiresTrailingSpaceAsLastCharacter() {
        #expect(detect("#") == nil)
        #expect(detect("# a") == nil)
        #expect(detect("## x") == nil)
    }

    @Test func nonBreakingSpaceDoesNotTrigger() {
        #expect(detect("#\u{00A0}") == nil)
    }

    @Test func windowThatDoesNotReachParagraphStartIsIgnored() {
        // The caller passed text that does not contain the paragraph start and does not start
        // at document offset 0: we cannot know whether "# " is at the start of a paragraph.
        #expect(detect("# ", start: 40) == nil)
        #expect(detect("long text without break # ", start: 40) == nil)
    }

    @Test func emptyAndUnrelatedInput() {
        #expect(detect("") == nil)
        #expect(detect(" ") == nil)
        #expect(detect("hello") == nil)
        #expect(detect("\n") == nil)
    }

    @Test func disabledTriggersAreIgnored() {
        let d = BlockTriggerDetector(enabled: [.blockQuote])
        #expect(detect("# ", using: d) == nil)
        #expect(detect("> ", using: d)?.trigger == .blockQuote)
    }
}

@Suite("Return triggers")
struct NewlineTriggerTests {
    @Test func codeFence() {
        let action = detect("```\n")
        #expect(action == BlockAction(trigger: .codeBlock, deleteRange: TextRange(location: 0, length: 4)))
        #expect(action?.style == .monostyled)
    }

    @Test(arguments: ["```swift\n", "```c++\n", "```objective-c\n", "``` \n", "```js  \n"])
    func codeFenceWithLanguageOrTrailingBlanks(text: String) {
        let action = detect("before\n" + text, start: 10)
        #expect(action?.trigger == .codeBlock)
        #expect(action?.deleteRange == TextRange(location: 10 + 7, length: text.utf16Length))
    }

    @Test(arguments: ["``\n", "````\n", "``` swift\n", "a```\n", "```swift code\n", "```\u{2028}x\n"])
    func notACodeFence(text: String) {
        #expect(detect(text) == nil)
    }

    @Test(arguments: ["---\n", "\u{2014}\n", "\u{2014}-\n", "--- \n"])
    func divider(text: String) {
        let action = detect("x\n" + text, start: 5)
        #expect(action == BlockAction(trigger: .divider, deleteRange: TextRange(location: 7, length: text.utf16Length)))
    }

    @Test(arguments: ["----\n", "--\n", "\u{2014}\u{2014}\n", "\u{2013}\n", "- - -\n", "***\n", "a---\n"])
    func notADivider(text: String) {
        #expect(detect(text) == nil)
    }

    @Test func returnTriggerNeedsParagraphStartInWindow() {
        #expect(detect("```\n", start: 3) == nil)
        #expect(detect("x\n```\n", start: 3)?.trigger == .codeBlock)
    }

    @Test(arguments: ["```\r", "```\u{2029}"])
    func otherBreaks(text: String) {
        #expect(detect(text)?.trigger == .codeBlock)
    }

    @Test func spaceAfterFenceIsNotATrigger() {
        #expect(detect("``` ") == nil)
        #expect(detect("--- ") == nil)
    }

    @Test func disabled() {
        let d = BlockTriggerDetector(enabled: [.codeBlock])
        #expect(detect("---\n", using: d) == nil)
        #expect(detect("```\n", using: d) != nil)
    }
}

@Suite("Coalesced insertions")
struct BurstTests {
    private func detect(_ text: String, inserted: Int, start: Int = 0) -> BlockAction? {
        detector.detect(TypingContext(textBeforeCaret: text, start: start), insertedLength: inserted)
    }

    @Test func spaceTriggerFollowedByTypedText() {
        // "# X" arrived as one change after the paragraph break.
        #expect(detect("a\n# X", inserted: 3, start: 10)?.deleteRange == TextRange(location: 12, length: 2))
    }

    @Test func triggerCharacterMustBeAmongInsertedUnits() {
        // "# " was typed earlier (e.g. the conversion was undone); only "X" is new.
        #expect(detect("# X", inserted: 1) == nil)
        #expect(detect("# XY", inserted: 2) == nil)
    }

    @Test func singleInsertionBehavesLikePlainDetect() {
        #expect(detect("## ", inserted: 1)?.trigger == .heading)
        #expect(detect("## x", inserted: 1) == nil)
    }

    @Test func returnTriggerFollowedByTypedText() {
        let action = detect("```\nab", inserted: 3)
        #expect(action == BlockAction(trigger: .codeBlock, deleteRange: TextRange(location: 0, length: 4)))
    }

    @Test func latestTriggerWins() {
        // Two paragraph starts inside one burst is not realistic, but the most recent
        // completed trigger is the one at the caret's paragraph.
        #expect(detect("x\n> ", inserted: 4)?.trigger == .blockQuote)
    }

    @Test func emojiInBurstDoesNotBreakDecoding() {
        #expect(detect("# 😀", inserted: 3)?.deleteRange == TextRange(location: 0, length: 2))
    }

    @Test func zeroOrNegativeInsertion() {
        #expect(detect("# ", inserted: 0) == nil)
    }
}

@Suite("UTF-16 offsets")
struct OffsetTests {
    @Test func emojiBeforeParagraph() {
        // "😀" is 2 UTF-16 units, "é" (precomposed) 1, "👨‍👩‍👧" 8.
        let text = "😀é👨‍👩‍👧\n## "
        let action = detect(text, start: 1000)
        #expect(action?.deleteRange == TextRange(location: 1000 + 2 + 1 + 8 + 1, length: 3))
    }

    @Test func combiningCharactersBeforeBreak() {
        let text = "e\u{0301}\u{0301}\n```\n" // e + 2 combining acute accents
        #expect(detect(text, start: 0)?.deleteRange == TextRange(location: 4, length: 4))
    }

    @Test func caretIsStartPlusUTF16Length() {
        #expect(TypingContext(textBeforeCaret: "a😀", start: 10).caret == 13)
    }

    @Test func lookbehindCoversLongestTrigger() {
        // Longest supported fence line + break before it must fit.
        let longest = "\n```objective-c++\n"
        #expect(longest.utf16Length <= BlockTriggerDetector.lookbehind)
    }
}
