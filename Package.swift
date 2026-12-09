// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pilcrow",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "Pilcrow", targets: ["Pilcrow"]),
    ],
    targets: [
        // Pure Swift, no AppKit: decides *what* to do for a given text + caret.
        .target(name: "MarkdownTriggerCore"),
        // Thin wrapper around AXUIElement / AXObserver for Notes.
        .target(name: "NotesAX"),
        // Accessibility trust status, onboarding helpers, System Settings deep links.
        .target(name: "Permissions"),
        // Menu bar app: settings, wiring, trigger engine.
        .executableTarget(
            name: "Pilcrow",
            dependencies: ["MarkdownTriggerCore", "NotesAX", "Permissions"]
        ),
        .testTarget(name: "MarkdownTriggerCoreTests", dependencies: ["MarkdownTriggerCore"]),
    ]
)
