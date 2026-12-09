#!/bin/zsh
# Builds a signed, notarized and stapled release of pilcrow.
#
#   scripts/release.sh 1.0.0            # full release
#   scripts/release.sh 1.0.0 --no-notarize   # sign only, for checking the build
#
# Output in dist/: pilcrow-<version>.zip (notarized, stapled app) and pilcrow.rb (the cask
# with version and sha256 filled in).
#
# Nothing secret lives in this repository:
# - PILCROW_DEVELOPER_ID: signing identity, default "Developer ID Application" (the first
#   matching certificate in the login keychain).
# - PILCROW_NOTARY_PROFILE: keychain profile for notarytool, default "pilcrow-notary".
#   Create it once with:
#     xcrun notarytool store-credentials pilcrow-notary --apple-id <id> --team-id <team>
set -euo pipefail
cd "${0:A:h}/.."

VERSION="${1:?usage: scripts/release.sh <version> [--no-notarize]}"
NOTARIZE=1
[[ "${2:-}" == "--no-notarize" ]] && NOTARIZE=0
IDENTITY="${PILCROW_DEVELOPER_ID:-Developer ID Application}"
PROFILE="${PILCROW_NOTARY_PROFILE:-pilcrow-notary}"
APP=build/pilcrow.app
ZIP="dist/pilcrow-$VERSION.zip"

echo "==> Building $VERSION (release, arm64)"
PILCROW_SIGN_IDENTITY="$IDENTITY" PILCROW_VERSION="$VERSION" PILCROW_TIMESTAMP=1 scripts/build-app.sh release
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv "$APP" 2>&1 | grep -E "^(Authority=Developer ID Application|Runtime Version|Timestamp)" || true

mkdir -p dist
rm -f "$ZIP"
if (( NOTARIZE )); then
    echo "==> Notarizing (profile $PROFILE)"
    SUBMIT="dist/pilcrow-$VERSION-submit.zip"
    ditto -c -k --keepParent "$APP" "$SUBMIT"
    xcrun notarytool submit "$SUBMIT" --keychain-profile "$PROFILE" --wait
    rm -f "$SUBMIT"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    spctl --assess --type execute --verbose=2 "$APP"
fi

ditto -c -k --keepParent "$APP" "$ZIP"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
sed -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" Casks/pilcrow.rb > dist/pilcrow.rb
echo "==> $ZIP"
echo "    sha256 $SHA"
echo "    cask   dist/pilcrow.rb"
(( NOTARIZE )) || echo "    (not notarized: Gatekeeper will block it on other Macs)"
