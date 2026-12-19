# pilcrow. The core tests run with SwiftPM; the app bundle is assembled by scripts/build-app.sh.

# Sign local builds like the release (Developer ID, same designated requirement), so dev builds
# and the installed app share one Device Control grant. IDENTITY="Apple Development" or IDENTITY=-
# (ad-hoc) for other builds; each needs its own grant.
IDENTITY ?= Developer ID Application
CONFIG ?= debug

.PHONY: all test build run release-dry icon clean

all: test build

# Package.resolved pins Sparkle; the build must not rewrite it (CI would see a dirty tree).
test:
	swift test --only-use-versions-from-resolved-file

build:
	IDENTITY="$(IDENTITY)" CONFIG=$(CONFIG) scripts/build-app.sh

# Quit a running instance first: `open` only re-activates an already-running app.
run: build
	@pkill -f "pilcrow.app/Contents/MacOS/Pilcrow" && sleep 1 || true
	open build/pilcrow.app

# Build, sign and notarize the current checkout without publishing anything.
release-dry:
	scripts/release-app.sh --dry-run

icon:
	swift scripts/make-icon.swift

clean:
	rm -rf .build build
