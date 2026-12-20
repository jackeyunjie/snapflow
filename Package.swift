// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SnapFlow",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SnapFlow",
            path: "Sources/SnapFlow",
            resources: [.process("TableExport/Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision"),
                .linkedFramework("WebKit")
            ]
        )
    ]
)
