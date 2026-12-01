// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Manijarness",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Prebuilt libghostty (GhosttyKit.xcframework) plus AppKit/SwiftUI terminal views.
        .package(url: "https://github.com/Lakr233/libghostty-spm.git", from: "2.2.0"),
    ],
    targets: [
        .executableTarget(
            name: "Manijarness",
            dependencies: [
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
                .product(name: "GhosttyKit", package: "libghostty-spm"),
            ],
            path: "Sources/Manijarness"
        ),
    ],
    swiftLanguageModes: [.v5]
)
