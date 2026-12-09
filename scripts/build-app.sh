#!/bin/zsh
# Builds build/pilcrow.app from the SwiftPM product and signs it.
#
#   scripts/build-app.sh [debug|release]
#
# Signing identity: $PILCROW_SIGN_IDENTITY, default "Apple Development" (any matching cert in
# the keychain). A stable identity keeps the Device Control grant across rebuilds; ad-hoc
# signing ("-") would reset it every time. Notarization comes in Phase 5.
set -euo pipefail
cd "${0:A:h}/.."

CONFIG="${1:-debug}"
IDENTITY="${PILCROW_SIGN_IDENTITY:-Apple Development}"
VERSION="${PILCROW_VERSION:-0.2.0}"
BUILD="${PILCROW_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
APP=build/pilcrow.app

swift build -c "$CONFIG" --product Pilcrow
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Pilcrow"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Pilcrow"
sed -e "s/\$(VERSION)/$VERSION/" -e "s/\$(BUILD)/$BUILD/" App/Info.plist > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"

codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "built $PWD/$APP ($CONFIG, $VERSION ($BUILD))"
