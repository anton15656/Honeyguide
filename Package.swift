// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Honeyguide",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Honeyguide", path: "Sources/Honeyguide")
    ]
)
