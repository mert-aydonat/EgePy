// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "PyEditor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "PyEditor",
            path: "Sources/PyEditor",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("WebKit"),
                .linkedFramework("SwiftUI"),
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
