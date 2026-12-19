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
# CFBundleVersion (Sparkle compares it: it must grow with every release). The result is
# build/pilcrow.app, always with the hardened runtime, with Sparkle.framework in Contents/Frameworks.
#
# SPARKLE_PUBLIC_KEY goes into Info.plist as SUPublicEDKey. Without it the build doesn't update
# itself (docs/RELEASE.md, "Sparkle key").
set -euo pipefail

# The public half of pilcrow's Sparkle EdDSA key (generate_keys --account pilcrow prints it).
# Public, so it lives here.
SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-dGXvt1rxReIkbvBglEZKWL0sT3xGAdwgd0Jk1VcEnc4=}"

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
# Package.resolved pins Sparkle; never rewrite it here (a changed file would make the release "-dirty").
swift build -c "$CONFIG" --arch arm64 --product Pilcrow --only-use-versions-from-resolved-file >&2
BINDIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"
BIN="$BINDIR/Pilcrow"

say "assemble $APP"
/bin/rm -rf "${APP:?}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
/bin/cp "$BIN" "$APP/Contents/MacOS/Pilcrow"
/bin/cp -R App/*.lproj App/AppIcon.icns "$APP/Contents/Resources/"
# SwiftPM copies the binary framework next to the executable; the executable's rpath
# (@executable_path/../Frameworks, Package.swift) finds it in the bundle. ditto keeps its symlinks.
ditto "$BINDIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
# The key is base64 (+ and /): | as the sed delimiter.
sed -e "s|\$(VERSION)|$SHORT|" -e "s|\$(BUILD)|$BUILDNUM|" -e "s|\$(SPARKLE_PUBLIC_KEY)|$SPARKLE_PUBLIC_KEY|" \
  App/Info.plist > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"
[[ -n "$SPARKLE_PUBLIC_KEY" ]] || say "no SPARKLE_PUBLIC_KEY: this build doesn't update itself"

case "$IDENTITY" in
  "Developer ID"*) TIMESTAMP=--timestamp ;;
  *) TIMESTAMP=--timestamp=none ;;
esac
sign() { codesign --force --options runtime "$TIMESTAMP" --sign "$IDENTITY" "$@"; }
say "sign with \"$IDENTITY\""
# Inside-out. The hardened runtime's library validation only loads frameworks signed by the same
# team, so Sparkle (signed by its own project) is re-signed with ours, in the order its
# documentation gives: the XPC services, the installer helper, the updater app, the framework.
B="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
[[ -d "$B/XPCServices/Installer.xpc" ]] && sign "$B/XPCServices/Installer.xpc"
[[ -d "$B/XPCServices/Downloader.xpc" ]] && sign --preserve-metadata=entitlements "$B/XPCServices/Downloader.xpc"
sign "$B/Autoupdate"
sign "$B/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign --identifier me.raddatz.pilcrow "$APP"
codesign --verify --strict --deep "$APP"
codesign -dvv "$APP" 2>&1 | grep -E '^(Identifier|TeamIdentifier|Authority=(Developer ID|Apple Development)|Timestamp)' >&2 || true
say "built $APP ($SHORT ($BUILDNUM))"
