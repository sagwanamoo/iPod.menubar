// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "iPodMenuBarApp",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "iPodMenuBarApp", targets: ["iPodMenuBarApp"])
    ],
    targets: [
        .executableTarget(
            name: "iPodMenuBarApp",
            resources: [
                .copy("Resources")
            ],
            swiftSettings: [
                .unsafeFlags(["-parse-as-library"])
            ]
        )
    ]
)
