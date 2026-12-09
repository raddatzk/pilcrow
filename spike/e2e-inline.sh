#!/bin/bash
# Types inline triggers with real (HID) keystrokes at the end of the focused note, then
# dumps the resulting paragraphs. Usage: ./e2e-inline.sh [seconds-per-key]
cd "$(dirname "$0")"
S=${1:-0.12}
./run.sh activate + end + key-hid return + key-hid cmd+shift+b + speed $S \
  + type-hid "p1 **bold** after" + key-hid return \
  + type-hid "p2 *star* and _under_ after" + key-hid return \
  + type-hid "p3 ~~gone~~ after" + key-hid return \
  + type-hid "p4 **a** b *c* d ~~e~~, f" + key-hid return \
  + type-hid "p5 snake_case_name 2*3*4 a**b**" + key-hid return \
  + type-hid "p6 **emoji 😀 x** y" + key-hid return \
  + type-hid "p7 ~~end~~" + key-hid return \
  + type-hid "p8 tail" \
  + wait 0.6 + lastlines 9 2>&1 | grep -E "  L[0-9]+:" | sed -E 's/\.AppleSystemUIFont//g; s/, Enthält Absätze, Erweitert//g'
