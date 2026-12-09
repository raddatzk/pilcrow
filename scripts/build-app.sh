#!/bin/zsh
# Builds build/pilcrow.app from the SwiftPM product and signs it.
#
#   scripts/build-app.sh [debug|release]
#
# Signing identity: $PILCROW_SIGN_IDENTITY, default "Apple Development" (any matching cert in
# the keychain). A stable identity keeps the Device Control grant across rebuilds; ad-hoc
# signing ("-") would reset it every time. Releases (scripts/release.sh) use Developer ID
# and PILCROW_TIMESTAMP=1 for a secure timestamp, which notarization requires.
set -euo pipefail
cd "${0:A:h}/.."

CONFIG="${1:-debug}"
IDENTITY="${PILCROW_SIGN_IDENTITY:-Apple Development}"
VERSION="${PILCROW_VERSION:-0.9.0}"
BUILD="${PILCROW_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
APP=build/pilcrow.app

swift build -c "$CONFIG" --product Pilcrow
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Pilcrow"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Pilcrow"
cp -R App/*.lproj "$APP/Contents/Resources/"
[[ -f App/AppIcon.icns ]] && cp App/AppIcon.icns "$APP/Contents/Resources/"
sed -e "s/\$(VERSION)/$VERSION/" -e "s/\$(BUILD)/$BUILD/" App/Info.plist > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"

if [[ "${PILCROW_TIMESTAMP:-0}" == 1 ]]; then TIMESTAMP=--timestamp; else TIMESTAMP=--timestamp=none; fi
codesign --force --options runtime "$TIMESTAMP" --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "built $PWD/$APP ($CONFIG, $VERSION ($BUILD))"
