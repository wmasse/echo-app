// swift-tools-version:6.2
import PackageDescription

// Module ownership (see Docs/ARCHITECTURE.md):
//   SFCore      models, store, service facades + backend protocols   (lead)
//   SFDesign    design tokens + embedded-control components           (lead)
//   SFProviders Spotify, Apple Music, keyless catalog, matching       (providers session)
//   SFEcho      Echo mix engine, blends, taste match, insights        (echo session)
//   SFSocial    share links, invites, friend sync, share cards        (social session)
let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "SpotifriendKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "SFCore", targets: ["SFCore"]),
        .library(name: "SFDesign", targets: ["SFDesign"]),
        .library(name: "SFProviders", targets: ["SFProviders"]),
        .library(name: "SFEcho", targets: ["SFEcho"]),
        .library(name: "SFSocial", targets: ["SFSocial"]),
    ],
    targets: [
        .target(name: "SFCore", swiftSettings: swift5),
        .target(name: "SFDesign", dependencies: ["SFCore"], swiftSettings: swift5),
        .target(name: "SFProviders", dependencies: ["SFCore"], swiftSettings: swift5),
        .target(name: "SFEcho", dependencies: ["SFCore"], swiftSettings: swift5),
        .target(name: "SFSocial", dependencies: ["SFCore"], swiftSettings: swift5),
        .testTarget(name: "SFCoreTests", dependencies: ["SFCore"], swiftSettings: swift5),
        .testTarget(name: "SFProvidersTests", dependencies: ["SFProviders"], swiftSettings: swift5),
        .testTarget(name: "SFEchoTests", dependencies: ["SFEcho"], swiftSettings: swift5),
        .testTarget(name: "SFSocialTests", dependencies: ["SFSocial"], swiftSettings: swift5),
    ]
)
