// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SpaceHog",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "SpaceHog",
            path: "Sources/SpaceHog"
        )
    ]
)
