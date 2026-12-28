// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ShareSheet",
    platforms: [.macOS(.v12)],
    targets: [
        // Sources/ShareSheet holds links to the sheet's own files in
        // ../KoreShare: SwiftPM refuses a target path outside the package.
        .target(name: "ShareSheet", path: "Sources/ShareSheet"),
        .testTarget(name: "ShareSheetTests", dependencies: ["ShareSheet"], path: "Tests/ShareSheetTests"),
    ]
)
