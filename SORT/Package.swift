// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SORT",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SortCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Sort", dependencies: ["SortCore"]),
        .testTarget(name: "SortCoreTests", dependencies: ["SortCore"]),
    ]
)
