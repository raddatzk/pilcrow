// swift-tools-version: 6.0
import PackageDescription

// Phase 1 spike: a throwaway probe for the Notes Accessibility surface on macOS 27.
// Built into PilcrowSpike.app by scripts/build.sh so TCC sees a real, signed bundle.
let package = Package(
    name: "PilcrowSpike",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(name: "PilcrowSpike")
    ]
)
