// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pilcrow",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "Pilcrow", targets: ["Pilcrow"]),
    ],
    dependencies: [
        // Self-updates (docs/RELEASE.md, "Self-updates"). The only dependency; a binary framework
        // that scripts/build-app.sh embeds in Contents/Frameworks and signs with our identity.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        // Pure Swift, no AppKit: decides *what* to do for a given text + caret.
        .target(name: "MarkdownTriggerCore"),
        // Thin wrapper around AXUIElement / AXObserver for Notes.
        .target(name: "NotesAX"),
        // Accessibility trust status, onboarding helpers, System Settings deep links.
        .target(name: "Permissions"),
        // Menu bar app: settings, wiring, trigger engine, updates.
        .executableTarget(
            name: "Pilcrow",
            dependencies: [
                "MarkdownTriggerCore", "NotesAX", "Permissions",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            // In the app bundle Sparkle.framework sits in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "MarkdownTriggerCoreTests", dependencies: ["MarkdownTriggerCore"]),
    ]
)
