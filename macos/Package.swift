// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Homeintosh",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "Homeintosh", targets: ["HomeintoshApp"])
    ],
    targets: [
        .executableTarget(
            name: "HomeintoshApp",
            path: "Sources/HomeintoshApp"
        )
    ]
)
