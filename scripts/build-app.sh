#!/bin/zsh
# Build and sign build/pilcrow.app (arm64).
#
#   scripts/build-app.sh                                   sign with "Developer ID Application"
#                                                          (secure timestamp), as released
#   IDENTITY="Apple Development" scripts/build-app.sh      development certificate
#   IDENTITY=- scripts/build-app.sh                        ad-hoc (local smoke test, no account)
#   CONFIG=debug scripts/build-app.sh                      debug build
#
# macOS ties the Device Control permission to the app's designated requirement (identity +
# bundle id). Building locally with the same Developer ID identity as the release means dev
# builds and the installed app share one grant; any other identity needs its own, and ad-hoc
# builds lose it on every rebuild.
#
# VERSION (default: git describe) sets CFBundleShortVersionString, the commit count sets
# CFBundleVersion. The result is build/pilcrow.app, always with the hardened runtime.
set -euo pipefail

REPO="${0:A:h:h}"
APP="$REPO/build/pilcrow.app"
IDENTITY="${IDENTITY:-Developer ID Application}"
CONFIG="${CONFIG:-release}"
VERSION="${VERSION:-$(git -C "$REPO" describe --tags --always --dirty 2>/dev/null || echo dev)}"
# v1.2.3 or v1.2.3-4-gabcdef (git describe after a tag) → 1.2.3; a bare commit hash → 0.0.0.
if [[ "${VERSION#v}" =~ '^[0-9]+(\.[0-9]+){0,2}([-+]|$)' ]]; then SHORT="${${VERSION#v}%%[-+]*}"; else SHORT=0.0.0; fi
BUILDNUM="$(git -C "$REPO" rev-list --count HEAD 2>/dev/null || echo 1)"

say() { echo "build-app: $*" >&2; }
cd "$REPO"

say "build pilcrow $VERSION ($CONFIG, arm64)"
swift build -c "$CONFIG" --arch arm64 --product Pilcrow >&2
BIN="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)/Pilcrow"

say "assemble $APP"
/bin/rm -rf "${APP:?}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
/bin/cp "$BIN" "$APP/Contents/MacOS/Pilcrow"
/bin/cp -R App/*.lproj App/AppIcon.icns "$APP/Contents/Resources/"
sed -e "s/\$(VERSION)/$SHORT/" -e "s/\$(BUILD)/$BUILDNUM/" App/Info.plist > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"

case "$IDENTITY" in
  "Developer ID"*) TIMESTAMP=--timestamp ;;
  *) TIMESTAMP=--timestamp=none ;;
esac
say "sign with \"$IDENTITY\""
codesign --force --options runtime "$TIMESTAMP" --identifier me.raddatz.pilcrow --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
codesign -dvv "$APP" 2>&1 | grep -E '^(Identifier|TeamIdentifier|Authority=(Developer ID|Apple Development)|Timestamp)' >&2 || true
say "built $APP ($SHORT ($BUILDNUM))"
