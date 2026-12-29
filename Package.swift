// swift-tools-version: 6.4
import PackageDescription

// Module graph and dependency rules: docs/ARCHITECTURE.md.
// Product names must not differ only by case (case-insensitive filesystem):
// the CLI product is `pisadlo`, so no other product may be named `Pisadlo`.
let package = Package(
    name: "Pisadlo",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "pisadlo", targets: ["PisadloCLI"]),
        .executable(name: "PisadloAppKit", targets: ["PisadloAppKit"]),
        .executable(name: "Brudnopis", targets: ["Brudnopis"]),
    ],
    targets: [
        // Standard library + Darwin only. No Foundation: keeps the CLI's startup minimal.
        .target(name: "PisadloWire"),
        // Pure logic. Foundation, never AppKit.
        .target(name: "PisadloCore"),
        // Unix domain socket adapters for the wire protocol.
        .target(name: "PisadloIPC", dependencies: ["PisadloWire"]),
        // UI-agnostic use cases; talks to a front end through ports.
        .target(name: "PisadloAppCore", dependencies: ["PisadloCore", "PisadloWire"]),
        // NSTextView-based editor component shared by both front ends. AppKit, never SwiftUI.
        // PisadloWire only for the percent-encoding of the DEBUG automation hook's replies.
        .target(name: "PisadloEditorKit", dependencies: ["PisadloCore", "PisadloWire"]),
        // In-memory fakes of the Core ports, for test targets only.
        .target(name: "PisadloTestSupport", dependencies: ["PisadloCore"]),

        .executableTarget(
            name: "PisadloCLI",
            dependencies: ["PisadloWire"],
            // The build system links Foundation into every executable; drop it (and any
            // other dylib the CLI does not actually use) so it is never loaded at startup.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-dead_strip_dylibs"])]
        ),
        .executableTarget(
            name: "PisadloAppKit",
            dependencies: ["PisadloAppCore", "PisadloEditorKit", "PisadloIPC"]
        ),
        .executableTarget(
            name: "Brudnopis",
            dependencies: ["PisadloAppCore", "PisadloEditorKit", "PisadloIPC"]
        ),

        .testTarget(name: "PisadloWireTests", dependencies: ["PisadloWire"]),
        .testTarget(name: "PisadloCoreTests", dependencies: ["PisadloCore", "PisadloTestSupport"]),
        .testTarget(name: "PisadloIPCTests", dependencies: ["PisadloAppCore", "PisadloCore", "PisadloIPC", "PisadloTestSupport"]),
        .testTarget(name: "PisadloAppCoreTests", dependencies: ["PisadloAppCore", "PisadloTestSupport"]),
        .testTarget(name: "PisadloEditorKitTests", dependencies: ["PisadloEditorKit"]),
        // Drives the built app + CLI; skipped unless PISADLO_E2E is set (see `make e2e`).
        // PisadloWire for the socket client and percent-encoding of the automation hook.
        .testTarget(name: "PisadloE2ETests", dependencies: ["PisadloWire"]),
    ],
    swiftLanguageModes: [.v6]
)
