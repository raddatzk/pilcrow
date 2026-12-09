#!/bin/zsh
# Runs PilcrowSpike.app through LaunchServices (so TCC attributes it to the bundle)
# and prints its output. Usage: ./run.sh status + focus + line --text
cd "${0:A:h}"
OUT=$(mktemp -t pilcrow-spike)
open -W -n --stdout "$OUT" --stderr "$OUT" build/PilcrowSpike.app --args "$@"
cat "$OUT"; rm -f "$OUT"
