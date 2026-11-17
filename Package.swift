// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "EgePy",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "EgePy",
            path: "Sources/EgePy",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("WebKit"),
                .linkedFramework("SwiftUI"),
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
