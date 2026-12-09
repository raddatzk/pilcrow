# Phase 1 spike report

Measured on 2026-12-09 on macOS 27.2.1 (26B131), Notes 4.13, Xcode 27.2 / Swift 6.4.2,
Apple Silicon, German system language, German QWERTZ keyboard layout.

The spike is `PilcrowSpike.app` (bundle ID `me.raddatz.pilcrow.spike`). `build.sh` builds
and signs it with a stable "Apple Development" identity, so the TCC grant survives rebuilds.
`run.sh` launches it through LaunchServices so TCC attributes it to the bundle and not to
the terminal. Commands are chained with `+`, e.g.
`./run.sh activate + line --text + block2 3 h 1`.
All tests ran against two throwaway notes in "On My Mac › Notes": "pilcrow spike test" and
"pilcrow long note".

## TL;DR

| Question | Answer |
|---|---|
| Does the core approach work? | **Yes.** All block and inline conversions work via AX + menu AXPress. Block conversions take ~8 ms, inline ~20–80 ms. |
| Permissions needed | **One:** "Device Control and Data Access" (DE: „Gerätesteuerung und Datenzugriff“), i.e. `kTCCServiceAccessibility`. No separate Input Monitoring grant was needed. |
| Per-target-app grant (`kAXTrustedCheckOptionTargetBundleIdentifier`) | **Does not exist in 27.2.** Not in the SDK headers or `.tbd` exports. The settings pane is the classic app list without per-target options. The system dialog **did** appear. 27.3 not verifiable here. |
| Trigger detection | **AXObserver** (`kAXValueChangedNotification` on the app element). No event tap needed. |
| Notes does Markdown itself while typing? | **No.** `## ` stays literal text. |
| ⌘Z | If the conversion runs without fixed sleeps, **one ⌘Z restores the raw Markdown** (block and inline). |
| Paste as Markdown | Exists in Notes 27 (Edit menu, no shortcut). AXPress works, and the full pasteboard backup/restore works. |

## 1. Permissions

- `kAXTrustedCheckOptionTargetBundleIdentifier` is **not** in the macOS 27.2 SDK (header
  `AXUIElement.h` and `HIServices.tbd` only export `kAXTrustedCheckOptionPrompt`).
- The permission is named **"Device Control and Data Access"**
  (`SecurityPrivacyExtension` → `Localizable.loctable`, key `ACCESSIBILITY`). The German
  name is „Gerätesteuerung und Datenzugriff“. It is still `kTCCServiceAccessibility`. The
  27.0/27.3 names in the brief ("Device Control", "System & App Protection Override") could
  not be confirmed for 27.2.
- `AXIsProcessTrustedWithOptions(prompt: true)` **did** show the system dialog on 27.2.1.
- The deep link `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`
  opens the right pane.
- After granting **only** Device Control:
  - `AXIsProcessTrusted` = true
  - `CGPreflightListenEventAccess` = true (before the grant: false)
  - `CGPreflightPostEventAccess` = true (before the grant: false)
  - A listen-only `CGEventTap` on keyDown works.
  - HID-level `CGEvent.post` works.
- Without a stable signing identity (ad-hoc signing) the grant would reset on every
  rebuild. The real app needs a fixed Developer ID / Apple Development identity during
  development too.

## 2. The note's text element

- Path: `AXApplication › AXWindow (AXStandardWindow) › AXSplitGroup ›
  AXScrollArea (id "Note Body Scroll View") › AXTextArea`.
- `AXTextArea` with `AXIdentifier = "Note[id=<UUID>]"`. This identifies the note body
  reliably, and the search field and sidebar have other roles and identifiers.
- Actions: `AXShowMenu`, `ICMacTextViewAccessibilityActionMakeTodo`.
- Parameterized attributes: `AXAttributedStringForRange`, `AXBoundsForRange`,
  `AXLineForIndex`, `AXRTFForRange`, `AXRangeForIndex`, `AXRangeForLine`,
  `AXRangeForPosition`, `AXReplaceRangeWithText`, `AXSharedTextElementForIndex`,
  `AXStringForRange`, `AXStyleRangeForIndex`.
- `AXAttributedStringForRange` exposes the formatting, so every conversion can be verified:
  - `AXStyleName`: `Titel`, `Überschrift`, `Unterüberschrift`, `Text`, `Feste Breite`, …
    These are **localized** names, so use them for change detection only, never for logic.
  - `AXFont.AXFontName` contains `Emphasized` (bold) or `Italic`.
  - `AXStrikethrough`, `AXLink`.
  - `AXListItemPrefix`: the checklist shows up as "Checklisteneintrag, nicht abgeschlossen".
- Tables and dividers are attachments (U+FFFC) in the text.

## 3. Reading the line: cost

| Call | Short note | 2500 lines / 166k chars |
|---|---|---|
| `AXSelectedTextRange` | 0.05 ms | 0.04–0.09 ms |
| `AXLineForIndex(sel)` | 0.1 ms | 0.04–1.3 ms |
| `AXRangeForLine` | 0.1 ms | 0.04–1.1 ms |
| `AXStringForRange(line)` | 0.05 ms | 0.04 ms |
| `AXInsertionPointLineNumber` | 0.08 ms | **105 ms** (first call after a big change), then 2 ms |
| `AXValue` (whole note) | 0.3 ms | 1.2–1.7 ms |

→ Use `AXSelectedTextRange` → `AXLineForIndex` → `AXRangeForLine` → `AXStringForRange`.
Avoid `AXInsertionPointLineNumber`.

Caveat: `AXRangeForLine` returns **visual (wrapped) lines**, not paragraphs. For block
triggers (prefix at paragraph start) the real implementation must check that the visual
line starts a paragraph, i.e. the character before it is `\n` or it is the start of the
text. This was not tested with long wrapped lines yet → Phase 2.

## 4. Trigger detection: AXObserver vs. event tap

- **AXObserver** on the app element with `kAXValueChangedNotification` /
  `kAXSelectedTextChangedNotification`:
  - Fires for every keystroke, 7–15 ms after the keyDown.
  - Sends 3–6 notifications per keystroke (several `SelectedTextChanged` plus one or two
    `ValueChanged`), so they must be deduplicated.
  - `userInfo` is **empty** (no `AXTextStateChange` / inserted text), so we read the line
    up to the caret and check the last character.
  - Also reports `AXStaticText`/`AXScrollBar` changes; filter on the `AXTextArea`.
- **CGEventTap (listen-only)** works with the same grant and sees keyDowns ~10 ms
  *earlier*. It adds nothing we need, because we have to read the text after Notes has
  inserted the character anyway.
- **Recommendation:** AXObserver for detection. Use synthetic keystrokes only for the
  typing-style reset (§6). No event tap.

## 5. Notes 27 menus and shortcuts (measured)

Format menu („Format“):

| Item (DE) | Meaning | Shortcut | `MainMenu.loctable` key |
|---|---|---|---|
| Titel | Title | ⇧⌘T | |
| Überschrift | Heading | ⇧⌘H | |
| Unterüberschrift | Subheading | ⇧⌘J | |
| Text | Body | ⇧⌘B | |
| Proportional (sic) | **Monostyled** | ⇧⌘M | `REH-G2-7es` |
| Aufzählungsliste / Spiegelstrichliste / Nummerierte Liste | lists | ⇧⌘7 / ⇧⌘8 / ⇧⌘9 | |
| Zitatblock | Block quote | ⌘´ (alternate ⌥⌘´) | |
| Checkliste | Checklist | ⇧⌘L | |
| Als erledigt markieren | Mark as checked | ⇧⌘U | |
| Tabelle | Table | ⌥⌘T | |
| Schrift › Fett / Kursiv / Unterstrichen | Bold / Italic / Underline | ⌘B / ⌘I / ⌘U | |
| Schrift › **Durchgestrichen** | Strikethrough | **none** | `RYE-hr-XlQ` |
| Schrift › Hervorheben | Highlight (new) | ⇧⌘E | |
| Schrift › Stil entfernen | Remove style | none | |

Edit menu („Bearbeiten“): „Als Markdown kopieren“ and **„Als Markdown einsetzen“**
(`6Ta-KT-c2V`, no shortcut), **„Trennlinie einfügen“ ⌘L** (`7P7-t0-ivO`), and
„Widerrufen“, whose title changes with the action („Eingabe widerrufen“,
„Stiländerung widerrufen“).

**Language-independent lookup:** items with a shortcut are found via
`AXMenuItemCmdChar` + `AXMenuItemCmdModifiers` (as the brief planned). Items without a
shortcut are found via Notes' own
`Notes.app/Contents/Resources/MainMenu.loctable`. It maps stable nib keys
(`<id>.title`) to the title in every language, so we look up the key, collect its titles
across all languages, and match the menu item. `AXIdentifier` values like `_NS:982` are
runtime-generated and not reliable.

## 6. Conversions

**Prerequisite: Notes must be frontmost.** In the background the menu items report
`AXEnabled = false`. AXPress then returns `.success` but does nothing. In practice this is
fine, since triggers come from typing in Notes.

**AXPress on a menu item is asynchronous.** It returns in ~0.1 ms, and Notes performs the
action a moment later on its main loop, while AX selection changes take effect
immediately. Fixed sleeps were flaky. The reliable pattern is
"press → poll `AXAttributedStringForRange` until the signature changes"; the effect is
visible after 1.5–5 ms.

### Block (prefix at line start)

1. Select the prefix and set `AXSelectedText = ""`.
2. AXPress the format item.
3. Poll until the style changes.

Takes ~8 ms in total. Verified:

| Input | Result |
|---|---|
| `#`, `##`, `###` | Heading / Subheading |
| `[] ` | Checklist |
| `> ` | Block quote (both quote items) |
| ```` ``` ```` | Monostyled ("Feste Breite") |
| `---` | Divider via Edit › „Trennlinie einfügen“ ⌘L |

### Inline (`**x**`, `_x_`, `~~x~~`)

1. Delete the closing marker, then the opening marker (closing first, so the offsets stay
   valid).
2. Select the inner text and AXPress.
3. Poll until the style changes.
4. Put the caret after the run.
5. **Reset the typing style** so the next characters are not formatted:
   - Bold/italic: a real **⌘B / ⌘I keystroke** via `CGEvent.post(tap: .cghidEventTap)`.
     AXPress at the caret did **not** work, with no delay or with up to 500 ms (Notes
     derives typing style for new text on its own). Deleting the closing marker last
     didn't help either.
   - Strikethrough: a second AXPress at the caret works (it has no shortcut anyway).

Verified with two conversions per line, emoji (UTF-16 surrogate pairs) inside the run, and
plain text before, between and after. ~20–80 ms per conversion.

## 7. Undo (⌘Z)

- If the steps run back to back (no fixed sleeps, only polling), Notes coalesces deletion
  and formatting into **one** undo group ("Eingabe widerrufen"). One ⌘Z restores the raw
  Markdown, e.g. `## undo two` as body text, or `p x **word**`. This held for block and
  inline conversions.
- With a 50 ms pause between deletion and format there were **two** steps: first
  „Stiländerung widerrufen“, then „Eingabe widerrufen“.
- → Keep each conversion tight. Don't sleep between the AX edit and the press.

## 8. Paste as Markdown (for templates)

- AXPress on Edit › „Als Markdown einsetzen“ works.
- Pasteboard: all items and all types are backed up, then restored, with the temporary
  item marked `org.nspasteboard.TransientType`. The restore worked (1 item, 4 types).
  `changeCount` still goes up, which clipboard managers that ignore the transient marker
  will see.
- What Notes' converter does with a test document:

| Markdown | Result |
|---|---|
| `#` | **Title** |
| `##` | Heading |
| `###`–`#####` | Subheading |
| `**` / `*` / `_` / `~~` | bold / italic / italic / strikethrough |
| `` `code` `` | **highlight "Markierung (Lila)"** (purple), not monospace |
| `[t](url)` | link |
| `-` | dashed list |
| `*` | bulleted list |
| `1.` | numbered list |
| nested lists | nested (3 levels tested) |
| `- [ ]` / `- [x]` | checklist open/checked |
| `>` / `>>` | quote / nested quote |
| fenced code | monostyled (language tag dropped) |
| GFM table | Notes table (bold in cells kept; alignment not checked) |
| `---` | divider |
| `![](...)` | link with the alt text |
| raw HTML | literal text |
| footnotes | literal text |

The context menu was not needed because the item is in the Edit menu.

## 9. Picker panel for the slash command

- An `NSPanel` with `.nonactivatingPanel` and `canBecomeKey = true`, positioned at the
  caret via `AXBoundsForRange`, becomes key **while Notes stays frontmost**.
- HID keystrokes (a, b, ↓, Return, Esc) went to the panel and **not** into the note.
- After closing, Notes still had the text area focused.
- **No extra permission or event tap is needed** for the picker.

## 10. Other findings / pitfalls

- **Keyboard layout:** synthetic shortcuts need layout-aware keycodes (`UCKeyTranslate`).
  On QWERTZ, keycode 6 is Y, so "⌘Z" by keycode was ⌘Y. B and I happen to share
  positions on QWERTY and QWERTZ.
- **Smart dashes:** with Edit › Substitutions › Smart Dashes on, typing `---` produces an
  em dash. The divider trigger must accept the substituted variants (to verify exactly in
  Phase 2).
- **Inherited styles:** new lines inherit paragraph style and font traits from the line
  before (e.g. text after a subheading). AXPress *toggles*, so formatting already-bold
  heading text makes it non-bold. Phase 3 must check the run's current state before
  pressing.
- **Test driver:** `CGEvent.postToPid` keystrokes are processed asynchronously and can
  interleave with AX selection changes. This put characters at wrong positions
  ("linrese", "nquoted"). Tests should insert text via AX or HID posting with waits.
  This is a test-tool artefact, not something users will see.

## Recommendations for Phase 2

1. Detection: one `AXObserver` per Notes PID (re-created when Notes relaunches), act only
   on `AXValueChanged` from the `AXTextArea` whose identifier starts with `Note[`,
   deduplicated by (value length, selection).
2. Only act if Notes is frontmost. The menu items need it anyway.
3. Menu cache:
   - Build it at startup and on Notes relaunch.
   - Look up items with a shortcut by cmd char + modifiers.
   - Look up the rest via the `MainMenu.loctable` keys.
4. Each conversion runs as one uninterrupted sequence with polling instead of sleeps,
   with a timeout and a clean abort (leave the text untouched if the press doesn't land).
5. The typing-style reset after inline bold/italic uses an HID keystroke with
   layout-aware keycodes.
