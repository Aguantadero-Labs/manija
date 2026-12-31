// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Manija",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Prebuilt libghostty (GhosttyKit.xcframework) plus AppKit/SwiftUI terminal views.
        // One version exactly: the framework is a binary its maintainer builds
        // and this project cannot build again to compare, and a new one comes
        // out most weeks. Taking one is then a change made here on purpose
        // (docs/building.md says how), not what `swift package update` brings.
        .package(url: "https://github.com/Lakr233/libghostty-spm.git", exact: "2.2.2026113001"),
        // The updater (Sparkle.xcframework, prebuilt) and the tools that sign a release.
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.10.1"),
    ],
    targets: [
        .executableTarget(
            name: "Manija",
            dependencies: [
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
                .product(name: "GhosttyKit", package: "libghostty-spm"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/Manija"
        ),
        // `swift test`: the app's logic that needs no window. `swift build`
        // and the production build leave it out.
        .testTarget(
            name: "ManijaTests",
            dependencies: [
                "Manija",
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
            ],
            path: "Tests/ManijaTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
