// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Spotifriend",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Spotifriend",
            path: "Sources/Spotifriend"
        )
    ]
)
