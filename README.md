<p align="center"><img src="docs/icon.png" width="128" alt="pilcrow icon"></p>

# pilcrow

Type Markdown in Apple Notes, get Notes formatting as you type.

pilcrow is a small menu bar app for macOS 27 on Apple Silicon. It watches the note you're
typing in and replaces Markdown with Notes' own formatting as soon as you finish a trigger.
`# ` becomes a title, `**bold**` becomes bold, and `/` inserts a template.

Notes stays the only place your notes live:
- pilcrow works through macOS Accessibility and Notes' own menus, the way a person would.
- It never reads or writes the Notes database.
- It uses no AppleScript for content, injects no code and uses no private APIs.
- It sends nothing about you or your notes over the network and doesn't log note content.
  The only download is the update feed from GitHub, once a day (switchable in Settings).

## What it does

**At the start of a paragraph**

| Type | Result |
|---|---|
| `# ` | Title |
| `## ` | Heading |
| `### ` | Subheading |
| `> ` | Block quote |
| `[] `, `[ ] `, `- [ ] ` | Checklist |
| ```` ``` ```` + Return | Monostyled |
| `---` + Return | Divider |

Lists (`- `, `* `, `1. `) are left to Notes, which already converts them.

**Anywhere in a paragraph**

| Type | Result |
|---|---|
| `**text**` or `__text__` | **bold** |
| `*text*` or `_text_` | *italic* |
| `~~text~~` followed by a space or punctuation | ~~strikethrough~~ |

`snake_case_names`, `2*3*4` and `a**b**` stay as they are.

**Templates**

1. Type `/` at the start of a paragraph or after a space. A list of your templates appears.
2. Keep typing to filter.
3. Press ↑/↓ to choose and ↩ to insert. esc closes the list.

The template is inserted with Notes' own "Paste as Markdown". Your clipboard is put back
afterwards.

Templates are Markdown files in `~/Library/Application Support/pilcrow/Templates`. To get
there, click "Templates" in the menu bar popover. They can use these placeholders:

| Placeholder | Result |
|---|---|
| `{{date}}`, `{{time}}`, `{{datetime}}` | `2026-12-09`, `14:05`, `2026-12-09 14:05` |
| `{{weekday}}` | `Wednesday` (in your language) |
| `{{date:d. MMMM yyyy}}` | any `DateFormatter` pattern |
| `{{clipboard}}` | the text on the clipboard |
| `{{cursor}}` | where the cursor goes after inserting |

**Undo**
- One ⌘Z right after a conversion brings back what you typed.
- Block quotes and templates with `{{cursor}}` take two.

**Menu bar**
- Click the icon (¶) for the main switch, a cheat sheet of the active triggers, a pause (an
  hour; right-click it for 15 minutes or until tomorrow) and the templates folder.
- Right-click the icon for a plain menu with the same switch, the welcome window and updates.
- Settings has three tabs: General (open at login, updates, permission), Triggers (a switch for
  each one) and Templates.

The app is in English and German.

## Install

```bash
brew install --cask raddatzk/tap/pilcrow
```

Or download `pilcrow-….dmg` from the [latest release](https://github.com/raddatzk/pilcrow/releases/latest), open it and drag pilcrow to Applications. It is signed with Developer ID and notarized.

pilcrow updates itself with [Sparkle](https://sparkle-project.org): it checks the latest GitHub
release once a day ("Check for updates every day" in Settings → General) and on "Check for Updates…". A
Homebrew install updates the same way; `brew upgrade` leaves it alone.

On first launch, pilcrow asks for one permission: **System Settings › Privacy & Security ›
Device Control and Data Access** (called Accessibility before macOS 27). It needs this to
read the text around the cursor in Notes, press Notes' Format menu items, and hold back your
keystrokes for the few milliseconds a conversion takes. No other permission is needed.

## Known limitations

- **Toggles:**
  - Notes' format menu items are toggles, and pilcrow can't always read the current state.
  - `> ` inside an existing quote, or `[ ] ` inside a checklist item, switches the style
    off.
  - In a block quote, `**x**` on text that is already bold makes it plain.
- **Strikethrough** converts one character later than bold and italic. Notes would
  otherwise keep typing struck through, and that can't be switched off from outside.
- **Smart Dashes:** if Smart Dashes is on, `--` + Return also makes a divider.
- **Links** (`[text](url)`) aren't converted while typing. Templates and Paste as Markdown
  handle them.
- **Template Markdown rules:** an empty `- ` line under text reads as a heading underline,
  and an empty `- [ ] ` stays text.
- **Very fast typing:** a conversion may wait for a short pause. Text is never moved or
  lost.

The phase reports in [`docs/`](docs) record every measurement behind these choices.

## Build

You need Xcode 27 (Swift 6) and macOS 27 on Apple Silicon.

```bash
make test        # MarkdownTriggerCore unit tests
make run         # build/pilcrow.app (signed with Developer ID, like the release) and launch it
```

The Device Control permission is tied to the signing identity. `make build` therefore signs
with Developer ID, so dev builds and the installed app share one grant. With
`IDENTITY="Apple Development"` or `IDENTITY=-` (ad-hoc), a build needs its own grant.

The only dependency is Sparkle 2 (self-updates), pinned in `Package.resolved`.
`scripts/build-app.sh` embeds `Sparkle.framework` and signs it with the app's identity. Debug
builds (`make build`, `make run`) and builds without a Sparkle public key don't update themselves.

Releases are built by CI from a `v*` tag:
- Developer ID signing, notarization and stapling,
- a GitHub release with the disk image (for downloading by hand), the zip and Sparkle's `appcast.xml`,
- and the cask in `raddatzk/homebrew-tap`.

No credentials or identities are stored in the repository. See
[docs/RELEASE.md](docs/RELEASE.md) for the setup and for local releases.
`scripts/make-icon.swift` (`make icon`) redraws the app icon.

**Layout**

| Path | What |
|---|---|
| `Sources/MarkdownTriggerCore` | Pure Swift detection and rendering (UTF-16 offsets), fully unit-tested |
| `Sources/NotesAX` | Thin Accessibility layer for Notes: text area, menus, observer, keystrokes |
| `Sources/Permissions` | Device Control status and prompt |
| `Sources/Pilcrow` | The menu bar app: engine, keystroke gate, template picker, onboarding |
| `spike/` | The measurement tool used to verify Notes' behaviour, plus end-to-end scripts |

## License

MIT, see [LICENSE](LICENSE).
