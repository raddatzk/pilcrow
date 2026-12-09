# Phase 2 report: block triggers

Tested 2026-12-09 on macOS 27.2.1, Notes 4.13, German UI, QWERTZ keyboard.
pilcrow runs as `build/pilcrow.app` (built by `scripts/build-app.sh`).
`spike/e2e-blocks.sh` types every trigger with real (HID) keystrokes; the spike app then
reads the result back through AX. Results were also checked visually.

## Acceptance

| Criterion | Result |
|---|---|
| All block triggers in an **iCloud note** | ✓ ("pilcrow e2e C iCloud") |
| … in a **new note** | ✓ (several new local notes) |
| … in a **long note (>2000 lines)** | ✓ 2500 lines / 166k characters: at the end, in the middle, and with `## ` typed in front of existing text |
| No noticeable delay | ✓ 3–25 ms per conversion (block quote ~20–50 ms, two menu presses). The menu cache is built ahead of time (70–180 ms once). |
| `MarkdownTriggerCore` tests | ✓ 32 tests / 4 suites (swift-testing) |

Typing speed: 120 ms/key and 60 ms/key → all 9 conversions correct. 30 ms/key (≈400 wpm,
stress test) → occasionally a trigger is missed. The text then stays as typed; nothing is
lost or moved.

## What happens per trigger

| Input | Notes result | Menu command(s) |
|---|---|---|
| `# ` | Heading | Format › Heading |
| `## `, `### ` | Subheading | Format › Subheading |
| `> ` | Block quote | Format › Block Quote, then Format › Body (see below) |
| `[] `, `[ ] `, `- [ ] `, `* [ ] ` | Checklist | Format › Checklist |
| ```` ``` ```` (+ optional language tag) + Return | Monostyled paragraph | Format › Monostyled |
| `---` + Return (also `—` + Return) | Divider | Edit › Insert Divider Line |

How a conversion works:

1. Delete the Markdown characters.
2. Press the menu item(s).

This is one uninterrupted sequence, with no sleeps.

Before anything changes, three checks must pass:

- Notes is frontmost.
- Every menu item is enabled.
- The Markdown characters are still exactly as typed.

## Undo

One ⌘Z right after a conversion restores the typed Markdown for `#`, `##`, `###`, the
checklist prefixes, ```` ``` ```` and `---`.

**Block quote needs two ⌘Z.** The extra Body press is its own undo step
("Stiländerung widerrufen"), then "Eingabe widerrufen" brings back `> `.

If the user keeps typing after the trigger, ⌘Z first removes the typed words. That is
normal Notes undo behaviour.

## Behaviour found in Notes (and how pilcrow deals with it)

- **Emptied paragraphs lose their style.**
  - If a paragraph contains only the prefix and the style is applied first, deleting the
    prefix resets the paragraph to body text.
  - → Always delete first, then style.
- **Block quote on an empty paragraph gets title-sized type.** This also happens when you
  use the menu by hand.
  - → pilcrow presses Body after Block Quote; the quote stays.
- **Smart Dashes:**
  - `--` and `---` both become `—`.
  - If Return follows quickly, the substitution and the paragraph break arrive as one change
    with a net loss of characters.
  - → Recognised when the text before ended in `-` and now ends in a paragraph break. A
    Backspace can't produce that.
- **Fast keystrokes can coalesce** into one change of up to several characters.
  - → Up to 4 characters count as typing, as long as the trigger key is among them.
  - Paste inserts more.
  - Undo/redo leave the restored text selected, so they never trigger.
- **Typing during a conversion:** keystrokes land at Notes' caret, so the deletion re-reads
  the live caret and restores it. Using the caret position from detection time moved text
  around in an early version.
- **Smart Lists:** `- ` becomes a dashed list item at once. `[ ] ` typed in it then turns
  it into a checklist, so `- [ ] ` works.
- **Verification by polling was removed for block triggers.** It cannot see subheadings
  (same caret frame as body text) or quotes (AX returns no attributed text for quoted
  paragraphs). Its false alarms re-inserted `## ` into paragraphs that had been converted
  correctly.
- **Table cells** are not the note body element (`AXTextArea` with `Note[…]` identifier),
  so `# ` in a cell stays text.
- **Notes quit/relaunch:** pilcrow detaches ("Notes not running") and re-attaches on
  launch without restarting.

## Known limitations

1. Typing `> ` inside an existing quote, or `[ ] ` inside an existing checklist item,
   *toggles* the style off. Notes' menu items are toggles, and the current state isn't
   reliably readable via AX (quoted text has no AX attributes; the checklist marker is a
   localized string).
2. Block quote needs two ⌘Z (see Undo).
3. With Smart Dashes on, `--` + Return also makes a divider. It can't be told apart from
   `---`.
4. Heading levels follow the brief: `#` → Heading, `##`/`###` → Subheading. Notes' own
   "Paste as Markdown" maps differently: `#` → Title, `##` → Heading, `###` → Subheading.
   Could become a setting.
5. Notes auto-capitalizes the first letter typed after a converted prefix. That is its
   normal behaviour at the start of a paragraph.
6. At extreme typing speeds (≈30 ms/key) a trigger can be missed. The text stays as typed.

## Not done yet (later phases)

- Inline triggers (Phase 3).
- Templates (Phase 4).
- Onboarding UI, settings window, login item, German localization of the menu, signing
  with Developer ID and notarization (Phase 5).
