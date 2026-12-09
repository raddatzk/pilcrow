# pilcrow: Live Markdown Formatting for Apple Notes (macOS 27)

> English translation of the original brief (German). This document is the
> reference for scope, phases and acceptance criteria.

## Goal

A small native macOS menu bar app (working title: `notesmark`, final name **pilcrow**)
that lets you type Markdown syntax in Apple Notes and converts it into Notes formatting
as you type (similar to ProNotes/NotesCmdr, which no longer work for me on macOS 27).
Notes stays the single source of truth for the data: the app never reads or writes the
Notes database directly and does not use AppleScript for content.

## Constraints

- Target OS: macOS 27 (Golden Gate), Apple Silicon. Swift 6, SwiftUI `MenuBarExtra`,
  Xcode project or SwiftPM + Xcode, whichever is cleanest.
- Notes has no plugin API. The only way in is the **Accessibility API**
  (AXUIElement, AXObserver) plus keyboard and menu events. No code injection,
  no private APIs, no SIP workaround.
- **No App Sandbox** (the AX APIs are not supported in sandboxed apps). Distribution as a
  Developer ID–signed, notarized app with Hardened Runtime. An Apple Developer account is
  available. Later, optionally, a Homebrew cask in my own tap.
- Permission model in macOS 27: the former "Accessibility" permission has been called
  "Device Control" since 27.0 and "System & App Protection Override" from 27.3 on.
  Grants are now per target app (new key `kAXTrustedCheckOptionTargetBundleIdentifier`,
  target `com.apple.Notes`, option "Ask First" in System Settings). In the 27.3 beta the
  system dialog for `AXIsProcessTrustedWithOptions` sometimes does not appear at all.
  The app therefore needs its own onboarding: check status, open System Settings via
  `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`, and
  explain what to enter there manually.
- Name: **pilcrow**. Bundle ID: `me.raddatz.pilcrow`.
  `os.Logger` subsystem = bundle ID. Cask name later: `pilcrow`.
- Icon / symbol: the pilcrow sign **¶**, i.e. the SF Symbol `paragraphsign`
  (menu bar icon).

## Features

### Block triggers (at the start of a line, triggered by Space or Return)

| Input | Result in Notes |
|---|---|
| `# ` | Heading |
| `## ` and `### ` | Subheading |
| `> ` | Block quote |
| `[] `, `[ ] `, `- [ ] ` | Checklist |
| ```` ``` ```` + Return | Monostyled paragraph |
| `---` + Return | Divider (new in Notes 27, if reachable via menu) |

Notes already handles lists (`- `, `* `, `1. `) on its own, so build **nothing** for those.

### Inline triggers (triggered by the closing character)

- `**text**` → bold, `*text*` / `_text_` → italic, `~~text~~` → strikethrough
- Optional, phase 3: `[text](url)` → link

### Templates (added later to the brief)

The core idea: type a **slash command** in a note, get a list of the available templates,
pick one, press **Return**, and it is inserted.

- Templates are **Markdown files** in a freely selectable folder (default:
  `~/Library/Application Support/pilcrow/Templates`; iCloud Drive should work too).
  Optional YAML front matter: `name`, `abbrev` (short name to filter/trigger by), `mode`
  (`insert` = insert at the cursor position | `newNote` = create a new note in the current folder).
- Placeholders: `{{date}}`, `{{date:<ICU format>}}`, `{{time}}`, `{{weekday}}`, `{{week}}`
  (ISO calendar week), `{{clipboard}}`, `{{cursor}}` (where the cursor ends up after insertion).
  Date and weekday in the system language.
- Triggers:
  1. **Primary: slash command.** Typing `/` at the start of a line (or after whitespace,
     so URLs, paths and dates like `1/2` don't trigger it) opens a small floating picker
     at the cursor (NSPanel, position via `AXBoundsForRange`). It lists the templates;
     typing further characters filters them (fuzzy), ↑/↓ moves, **Return inserts**,
     Esc cancels and leaves the typed text untouched. On insert, the `/query` text is
     removed from the note.
  2. Secondary, optional: a configurable global shortcut that opens the same picker, and
     the menu bar (list of templates, "Open Templates Folder", "Reload").
  3. Dropped for now: the `;;<abbrev>` text expansion from the first draft; the slash
     picker covers it (`/abbrev` + Return).
- Open questions for the spike: can the picker capture ↑/↓/Return/Esc **without** an
  event tap that consumes keys (which would require Input Monitoring / PostEvent)?
  Options: the panel becomes key window while the query is typed into it, vs. the query
  stays in the note and only the selection keys are intercepted. Whichever needs fewer
  permissions and does not break Notes' focus/undo wins.
- Insertion: the template is rendered (placeholders replaced) and inserted through the
  Markdown insertion path described below.
- `{{cursor}}`: when rendering, insert a unique marker; after inserting, search for it via
  AX in the current line/note, select it and delete it so the cursor sits there.
- `mode: newNote`: create a new note via the "New Note" menu item using AXPress, then
  insert as above.
- Reload the templates folder on changes (FSEvents/DispatchSource).

### Markdown insertion (separate feature, also used by templates)

Insert arbitrary Markdown (e.g. from the clipboard or a file) into a note as proper Notes
formatting. Templates use the same path internally.

- Preferred mechanism: put the Markdown on the pasteboard and trigger Notes' own
  **"Paste as Markdown"** menu item (Edit menu, macOS 27, if it exists; verify in the
  spike) via AXPress, so Apple's converter does the work.
- The pasteboard is backed up **completely** beforehand (all items and types) and
  restored afterwards. The temporary entry is marked as `org.nspasteboard.TransientType`
  so clipboard managers ignore it.
- **Notes only supports a reduced feature set**, so pilcrow normalizes the Markdown
  *before* handing it over, with a defined, tested mapping instead of whatever the
  converter happens to do. Starting point (every row to be verified in the spike):

  | Markdown | Notes | Handling |
  |---|---|---|
  | `#` | Title or Heading (tbd) | native |
  | `##`, `###` | Heading / Subheading | native |
  | `####`–`######` | – | downgrade to Subheading or bold body text |
  | `-`, `*`, `1.` lists, nesting | bulleted / dashed / numbered lists | native, check nesting depth |
  | `- [ ]`, `- [x]` | checklist (checked/unchecked) | native |
  | `>` | block quote | native; nested quotes flattened |
  | `**`, `*`/`_`, `~~` | bold, italic, strikethrough | native |
  | `` `code` `` (inline) | – (no inline monospace) | tbd: keep backticks or plain text |
  | fenced code block | monostyled paragraph | native |
  | `[text](url)` | link | native |
  | tables (GFM) | Notes table | native, check alignment/inline formatting in cells |
  | `---` | divider (Notes 27) | if supported, else dropped |
  | images `![]()` | – | downgrade to link |
  | raw HTML, footnotes, definition lists | – | stripped / converted to plain text |

- Normalization lives in a pure Swift module (no AppKit) with unit tests, like
  `MarkdownTriggerCore`.
- Fallback if "Paste as Markdown" is missing or unreliable: tbd after the spike (e.g.
  converting to RTF/HTML on the pasteboard and pasting normally, then verifying the result).

### Behavior

- Only active when Notes is frontmost **and** focus is in the note's text
  (not in the search field, not in the sidebar, not in table cells if that can't be done
  reliably).
- The Markdown characters are removed, the formatting is applied, and afterwards the
  cursor is where the user expects it.
- A ⌘Z right after a conversion should ideally restore the raw text. Investigate how
  Notes' undo history behaves and document what is feasible.
- The pasteboard is not touched by the Markdown triggers. Only Markdown insertion
  (and therefore templates) uses it, with a full backup and restore as described above.
- Menu bar: global on/off, individual triggers on/off, permission status,
  "Launch at Login" (`SMAppService`), Quit.

## Technical approach (to be verified in the spike)

- **Detecting triggers:** either an `AXObserver` on `com.apple.Notes`
  (`kAXValueChangedNotification` or `kAXSelectedTextChangedNotification`) or a
  `CGEventTap` (listen-only) on keyDown. Weigh pros and cons, especially which additional
  TCC permissions would be required (Input Monitoring / PostEvent). I prefer as few
  permissions as possible.
- **Reading the line:** don't read the whole `AXValue` on every keystroke. Use
  `AXInsertionPointLineNumber`, `AXRangeForLine`, `AXStringForRange` and
  `AXSelectedTextRange` instead.
- **Converting:** select the range via `kAXSelectedTextRangeAttribute`, remove the
  Markdown characters (`kAXSelectedTextAttribute` = "" or key events), then apply the
  formatting via **menu items in Notes' Format menu using AXPress**.
  Find menu items **language-independently** via `AXMenuItemCmdChar` +
  `AXMenuItemCmdModifiers` (or the position in the menu) rather than by German or English
  titles. Read the shortcuts once at startup and cache them. Fallback: synthetic keyboard
  shortcuts.
- Expected Notes shortcuts (**verify** in the spike, don't assume): Title ⇧⌘T,
  Heading ⇧⌘H, Subheading ⇧⌘J, Body ⇧⌘B, Monostyled ⇧⌘M, Checklist ⇧⌘L, bold ⌘B,
  italic ⌘I.

## Architecture

- `MarkdownTriggerCore`: pure Swift module without AppKit. Takes line text + cursor
  position + the triggering character and returns an action (which range to delete, which
  formatting to apply). **Fully covered by unit tests**, including edge cases (asterisks in
  the middle of a word, `**` with no content, escaping with `\*`, Unicode/emoji,
  UTF-16 offsets ↔ AX ranges).
- `MarkdownNormalizer` (name tbd): pure Swift module that maps arbitrary Markdown onto the
  subset Notes supports (see the table above) and renders template placeholders. Fully
  unit-tested.
- `NotesAX`: thin wrapper around AXUIElement/AXObserver (finding elements, reading and
  setting ranges, menu lookup, AXPress). Cleanly typed errors, no crash when Notes quits
  or restarts.
- `Permissions`: status, onboarding, deep links into System Settings.
- `App`: MenuBarExtra, settings (UserDefaults), login item, logging via `os.Logger`
  (one category per module, no note content in logs).

## Phases and acceptance criteria

**Phase 0: Setup**
- Copy this brief, in English, into a `vision.md` in the project directory.

**Phase 1: Spike (first! Then stop and report the results)**
- A command-line tool or minimal app that demonstrates on macOS 27: obtaining per-target-app
  permission for Notes, finding the note's text element (print role and attributes),
  reading the current line and cursor range, selecting a range, triggering a Format menu
  item via AXPress.
- Also check: does "Paste as Markdown" exist in Notes 27's Edit menu, can it be triggered
  via AXPress, and what does it do with each row of the Markdown table above; how a
  picker panel can receive ↑/↓/Return/Esc for the slash command without extra
  permissions.
- Report: what works, what doesn't, which permissions are actually required, which
  trigger detection is recommended, what the actual menu shortcuts are, how ⌘Z behaves.

**Phase 2: Block triggers**
- All block triggers from the table work in an iCloud note, in a new note and in a long
  note (>2000 lines) without noticeable delay.
- Tests for `MarkdownTriggerCore` green.

**Phase 3: Inline triggers**
- Bold, italic and strikethrough work, including several times per line, and the cursor
  ends up in the right place afterwards.

**Phase 4: Markdown insertion and templates**
- Markdown insertion works with the normalization mapping; unsupported elements degrade
  as documented, never silently disappear without a rule.
- Slash-command picker lists the templates, filters as you type, inserts on Return,
  cancels cleanly on Esc; `{{cursor}}` and `mode: newNote` work.
- Pasteboard is fully restored afterwards (all items and types).
- Tests for the normalizer and placeholder rendering green.

**Phase 5: Polish and distribution**
- Onboarding, settings, login item, optionally links.
- Build script: archive, signing (Developer ID), `notarytool`, staple, DMG or ZIP.
  Optionally a GitHub Actions workflow and a cask template.
- README covering setup, permissions and known limitations.

## Out of scope

- No Markdown export or import (Notes does that itself), no sync, no AI features.
- No iOS/iPadOS support.
- No access to the Notes SQLite database.

## Way of working

- Start with phase 0 and stop after each phase, report briefly and wait for my OK.
- Don't assume anything that can be measured in phase 1. Apple's behavior has changed
  under macOS 27, so verify rather than implement from memory.
- Small, traceable commits. No secrets or signing identities in the repo; notarization
  credentials come from the keychain profile (`notarytool store-credentials`).
