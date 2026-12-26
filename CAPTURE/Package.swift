// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CAPTURE",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "CaptureCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Capture", dependencies: ["CaptureCore"]),
        .testTarget(name: "CaptureCoreTests", dependencies: ["CaptureCore"]),
    ]
)
