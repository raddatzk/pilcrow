#!/bin/zsh
# End-to-end check for Phase 2 block triggers. Types every trigger into the focused
# Notes note (at its end) via HID keystrokes and dumps the resulting paragraphs.
#   ./e2e-blocks.sh [seconds-per-key, default 0.03]
cd "${0:A:h}"
SPEED=${1:-0.03}
./run.sh activate + end + speed $SPEED + key-hid return + key-hid return + wait 0.3 \
 + type-hid "# Heading one" + wait 0.3 + key-hid return + wait 0.2 \
 + type-hid "## Sub two" + wait 0.3 + key-hid return + wait 0.2 \
 + type-hid "### Sub three" + wait 0.3 + key-hid return + wait 0.2 \
 + type-hid "> quote" + wait 0.3 + key-hid return + key-hid return + wait 0.2 \
 + type-hid "[] check a" + wait 0.3 + key-hid return + key-hid return + wait 0.2 \
 + type-hid "[ ] check b" + wait 0.3 + key-hid return + key-hid return + wait 0.2 \
 + type-hid "- [ ] check c" + wait 0.3 + key-hid return + key-hid return + wait 0.2 \
 + type-hid '```' + key-hid return + type-hid "code()" + wait 0.3 + key-hid return + key-hid cmd+shift+b + wait 0.2 \
 + type-hid "---" + key-hid return + type-hid "after divider" + wait 0.6 \
 + lastlines 18 2>&1 | grep -E "  L[0-9]+:" | sed -E 's/\.AppleSystemUIFont//g; s/, Enthält Absätze, Erweitert//g'
