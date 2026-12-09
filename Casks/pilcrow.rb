# Homebrew cask for pilcrow. scripts/release.sh writes a copy with version and sha256 filled
# in to dist/pilcrow.rb; publish that in a tap (e.g. <owner>/homebrew-tap) after uploading
# the zip to the GitHub release. Replace OWNER below once the repository is public.
cask "pilcrow" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/OWNER/pilcrow/releases/download/v#{version}/pilcrow-#{version}.zip"
  name "pilcrow"
  desc "Live Markdown formatting for Apple Notes"
  homepage "https://github.com/OWNER/pilcrow"

  # Apple Silicon only; the app itself requires macOS 27 (LSMinimumSystemVersion).
  depends_on arch: :arm64

  app "pilcrow.app"

  uninstall quit: "me.raddatz.pilcrow"

  zap trash: [
    "~/Library/Application Support/pilcrow",
    "~/Library/Preferences/me.raddatz.pilcrow.plist",
  ]
end
