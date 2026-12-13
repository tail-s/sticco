// swift-tools-version: 5.10
// Tools 5.10 keeps the Swift 5 language mode without a per-target setting,
// which multi-arch (universal) builds on older Xcode versions reject.
import PackageDescription

let package = Package(
    name: "Sticco",
    platforms: [.macOS(.v14)],
    dependencies: [
        // In-app updates: downloads, verifies (EdDSA) and installs a new release when the user asks for it.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "Sticco",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Sticco",
            // Where Sparkle.framework is found: next to the binary in .build, in Contents/Frameworks in the app.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path",
                                           "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "SticcoTests", dependencies: ["Sticco"], path: "Tests/SticcoTests"),
    ]
)
