// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Retile",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure layout and workspace logic. No AppKit, no window access.
        .target(name: "TileCore"),
        .executableTarget(name: "Retile", dependencies: ["TileCore"]),
        // Throwaway windows for trying the app without touching real ones.
        .executableTarget(name: "Fixture"),
        .testTarget(name: "TileCoreTests", dependencies: ["TileCore"]),
    ]
)
