#!/bin/zsh
# Builds PilcrowSpike.app (bundle ID me.raddatz.pilcrow.spike) and signs it.
# A stable signing identity keeps the TCC grant across rebuilds; ad-hoc signing would not.
# Identity comes from $PILCROW_SIGN_IDENTITY (default: any "Apple Development" cert in the keychain).
set -euo pipefail
cd "${0:A:h}"

IDENTITY="${PILCROW_SIGN_IDENTITY:-Apple Development}"
APP=build/PilcrowSpike.app

swift build -c debug 2>&1 | grep -v "^\[" || true
BIN=$(swift build -c debug --show-bin-path)/PilcrowSpike
[[ -x "$BIN" ]] || { echo "build failed"; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/PilcrowSpike"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>me.raddatz.pilcrow.spike</string>
  <key>CFBundleName</key><string>PilcrowSpike</string>
  <key>CFBundleDisplayName</key><string>pilcrow spike</string>
  <key>CFBundleExecutable</key><string>PilcrowSpike</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP" && echo "built and signed: $PWD/$APP"
