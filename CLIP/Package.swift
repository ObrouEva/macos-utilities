// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CLIP",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "ClipCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Clip", dependencies: ["ClipCore"]),
        .testTarget(name: "ClipCoreTests", dependencies: ["ClipCore"]),
    ]
)
