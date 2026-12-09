# Phase 4 report: templates via slash command

Tested 2026-12-09 on macOS 27.2.1, Notes 4.13, German UI, QWERTZ keyboard, using real
(HID) keystrokes from the spike tool. Results were read back through AX and checked
visually in Notes.

## How it works for the user

1. Type `/` at the start of a paragraph or after a space. A small list of templates
   appears under the line.
2. Keep typing to filter (`/mee`). The text stays in the note while you type.
3. ↑/↓ choose a template, and ↩ or ⇥ inserts it. esc closes the list and leaves the text.
4. The list closes on its own when you type a space, a line break or another `/`, move the
   caret away, or when nothing matches. In those cases ↩ is a normal Return again.
5. A `/` inside a word stays text and does not open the list: `and/or`, `1/2`, URLs.

**Template location:** templates are Markdown files (`.md`, `.markdown`, `.txt`) in
`~/Library/Application Support/pilcrow/Templates`. The file name is the template's name.
The folder is read each time the list opens, so changes show up at once. On first use the
folder is created with three examples: Meeting, Daily note and Quote from clipboard. The
menu has "/ Insert template" (on/off) and "Open Templates Folder…".

**Matching:** a name that starts with the query comes first, then names where a word starts
with it, then names that contain it. Case and accents are ignored. At most 8 names are
shown.

## Placeholders

| Placeholder | Result |
|---|---|
| `{{date}}` / `{{time}}` / `{{datetime}}` | `2026-12-09` / `14:05` / `2026-12-09 14:05` |
| `{{weekday}}` | `Wednesday`, in the current language |
| `{{date:FORMAT}}` | the date in a custom `DateFormatter` pattern, e.g. `{{date:d. MMMM yyyy}}` |
| `{{clipboard}}` | the plain text on the clipboard before the insertion |
| `{{cursor}}` | where the caret ends up |

Unknown placeholders stay as they are.

## How insertion works

1. Render the placeholders. `{{cursor}}` becomes an invisible marker (U+2063).
2. Select `/query` in the note.
3. Save the whole pasteboard (every item, every type) and put the Markdown on it. The
   Markdown goes in as plain text and as `net.daringfireball.markdown`, marked
   `org.nspasteboard.TransientType`.
4. Press Edit › Paste as Markdown. It replaces the selection, and the text arrives after
   about 10 ms.
5. Restore the pasteboard, unless another app wrote to it meanwhile.
6. Find the marker in the inserted text, delete it and leave the caret there.

The keystroke gate holds keys typed meanwhile and releases them afterwards, so they land at
the cursor.

## Results

| Scenario | Result |
|---|---|
| Meeting / Daily / Clipboard example in a new iCloud note | ✓ heading, bold, subheadings, list, checklist, quote; caret at `{{cursor}}` |
| Filter, ↓ selection, esc, no match + ↩, slash inside a word | ✓ |
| Typing right after ↩ at 20 ms per key (3 runs) | ✓ the text lands at the cursor |
| Note with 2500 lines | ✓ |
| Pasteboard after insertion | ✓ previous content back (checked with `pbpaste`) |
| Duration | 20–50 ms from ↩ to caret in place |
| `MarkdownTriggerCore` tests | ✓ 63 tests / 10 suites |

## Findings

- **Undo takes two steps when the template has `{{cursor}}`.**
  - The first ⌘Z restores the (invisible) cursor marker. The second removes the template
    and brings back `/query`.
  - Templates without `{{cursor}}` need one ⌘Z.
  - Notes runs the paste asynchronously, so deleting the marker afterwards is its own
    undo step.
  - Pasting over the selected `/query` saved a third step.
  - The marker is U+2063, which draws nothing. U+E000 worked too, but after an undo it
    showed up as a box.
- **Notes' Markdown import sets some rules for templates:**
  - `#` becomes the note title style.
  - A line with only `- ` under text is a Setext heading underline, so the text above
    becomes a heading.
  - An empty `- [ ] ` is not recognised.
  - The examples avoid all of these.
- **Inserting mid-paragraph** (`x /meet`): the first line of the template joins the
  paragraph, so a heading there becomes bold body text. That is Notes' paste behaviour.
- **Focus notifications:** Notes reports a focus change for the same text view when
  pilcrow's list appears. Only a focus change to a different element closes the list.
- **Startup race:** pilcrow didn't count keys right after it started; it does now.
  - Fixed: after pilcrow starts, keys are counted from the first text change.
  - Unchanged: the menu cache build (~90 ms) can still merge the keys typed during it into
    one change, so a `/` typed in those 90 ms may not open the list.
- **The pasteboard restore is a full copy.**
  - Items that only *promise* data are saved as whatever they provide at that moment.
  - The pasteboard `changeCount` goes up by two.
  - Clipboard managers that ignore the transient marker see one extra entry.

## Not done / next

- Template subfolders and front matter (e.g. a display name). The flat file-name approach
  covers the brief.
- A setting for the template folder location (Phase 5).
- Screenshots of the list: capturing windows needs Screen Recording permission, which the
  test setup doesn't have. Its size and position were checked through the window list.
