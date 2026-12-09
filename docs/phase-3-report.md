# Phase 3 report: inline triggers

Tested 2026-12-09 on macOS 27.2.1, Notes 4.13, German UI, QWERTZ keyboard.
`spike/e2e-inline.sh` types inline triggers with real (HID) keystrokes; the spike app then
reads the result back through AX. Results were also checked visually.

## Triggers

| Input | Result | Fires on |
|---|---|---|
| `**text**`, `__text__` | bold | the closing delimiter |
| `*text*`, `_text_` | italic | the closing delimiter |
| `~~text~~` | strikethrough | the character after the closing `~~` (space, punctuation, Return) |

The rules are a conservative subset of CommonMark emphasis:

- Both delimiters are in one paragraph.
- The content is non-empty, does not start or end with whitespace, and does not contain the
  delimiter.
- Delimiter runs must be exactly the delimiter's length.
- The opening delimiter must not follow a letter or digit, and must not follow a backslash.

So `snake_case_name`, `2*3*4`, `a**b**`, `***x***` and escaped delimiters stay text.

Links (`[text](url)`) are not done. Notes' "Add Link" opens an interactive popover, and
filling it from outside would be fragile. Paste as Markdown handles links.

## Results

| Scenario | Result |
|---|---|
| New local note, 120 / 60 / 30 ms per key | ✓ all cases (several per line, emoji inside, plain text before/after) |
| iCloud note | ✓ |
| Note with 2500 lines (end and middle) | ✓ 30–40 ms per conversion |
| Inside heading, block quote, checklist | ✓ (see "already formatted" below) |
| Undo | ✓ one ⌘Z restores the typed Markdown |
| Stress: `x **b** _a_ ~~s~~ **bb** end` at 120 / 30 / 15 / 10 / 6 ms per key | ✓ 24 of 24 runs correct (after the fixes below) |
| Block triggers (Phase 2 e2e) | ✓ unchanged, at 120 and 30 ms per key |
| `MarkdownTriggerCore` tests | ✓ 49 tests / 7 suites (with parameterized cases) |

A conversion takes 12–40 ms.

## How a conversion works

1. Using AX, delete the closing delimiter, then the opening one, and select the content.
2. Press Format › Font › Bold / Italic / Strikethrough. If the content already has that
   format, skip the press. For example, `**x**` in a heading would otherwise lose its bold.
3. Post → straight to the Notes process (`CGEvent.postToPid`). Notes runs menu presses
   asynchronously in its main loop, but before events posted to it afterwards. So → collapses
   the selection at the end of the formatted content, after the format has landed, with no
   polling of the formatting.
   - Polling fails inside block quotes, where AX returns no attributes.
4. Put the caret back:
   - **Nothing typed after the closing delimiter:** Notes would keep typing in bold/italic,
     so post ⌘B/⌘I to Notes, which switches the typing style back. The key codes come from
     the current keyboard layout (`UCKeyTranslate`).
   - **Characters typed after it:** put the caret behind them.

**Strikethrough can't be switched off at the caret from outside.** It has no shortcut, and
neither AXPress at the caret (even after waiting for the menu check mark) nor a second press
had any effect. That is why `~~text~~` waits for the next character: once it exists, typing
continues with that character's style.

## Fast typing and the keystroke gate

AX reports a change only after Notes has handled a key. A fast typist's next keys can
already be on their way to Notes by then. A key that arrives while pilcrow has the content
selected would replace it. In the first version this lost a character at 10 ms per key.

The fix is `KeystrokeGate`, an active event tap on its own thread:

- **It counts keys in flight.** These are text keys passed on to Notes whose change pilcrow
  hasn't seen yet, each with a timestamp. Keys older than 150 ms are dropped, so the count
  can't drift.
- **It converts only when nothing is in flight.** Checking the count and starting the
  conversion is one atomic step. Otherwise the conversion is deferred. The next change, or a
  retry 20 ms later, picks it up, and the detector then scans everything typed since.
  Deferred typing can hold more than one trigger; they are converted from the caret
  backwards.
- **It holds keys during a conversion.** Further keys wait in the tap and are let through
  afterwards, in order.

Measured: while the tap blocks on one event, the window server does not deliver earlier
events to Notes either. So the gate cannot "wait for Notes to catch up". It can only keep new
keys out while pilcrow edits. An attempt that did wait produced 150 ms stalls and missed
triggers.

The tap runs off the main thread so that holding keys never blocks the engine. Notes may
need pilcrow's main thread while it handles the ⌘B/⌘I menu shortcut, because pilcrow lives
in the menu bar. With the tap on the main thread this cost about 30 ms stalls.

The gate is active only while Notes is frontmost. It needs no permission beyond
Accessibility.

Also fixed: reading length and selection takes two AX calls, and Notes can handle a key in
between. Reads now repeat until both agree.

## Behaviour and limitations

1. **Already formatted:**
   - Inside a heading, `**x**` only removes the delimiters, because heading text is already
     bold. Italic in a heading works (bold italic).
   - Inside a block quote, AX doesn't expose formatting, so pilcrow always presses. `**x**`
     in an already bold quoted run would toggle it off. This is rare.
2. **Strikethrough fires one character later** (see above).
3. **Very fast typing:** a conversion may be deferred until a short pause (20 ms after the
   last change). It still happens; the text never moves.
4. **Smart Quotes / autocorrect:**
   - In tests, Notes capitalised the first letter of a line (`x` → `X`).
   - A lone `i` became `I` once. Notes did that after the conversion; it is Notes' own
     autocorrect.
5. **Links:** not supported (see above).
6. **Intraword emphasis** (`un*frigging*believable`) stays text on purpose.

## Spike additions

- `inline4 <marker> <reset> <menu path>`: a conversion without polling, used to measure the
  → ordering and the reset variants (`press`, `pollpress`, `markpress`, `keyb`, `keyi`).
- `here`: the paragraph at the caret, with its styles.
- `e2e-inline.sh [seconds-per-key]`.
