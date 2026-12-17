// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "atst",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "atst", targets: ["atst"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.0"),
        .package(url: "https://github.com/jaywcjlove/PermissionFlow.git", exact: "2.11.4")
    ],
    targets: [
        .executableTarget(
            name: "atst",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "PermissionFlow", package: "PermissionFlow")
            ],
            path: "Sources/atst"
        ),
        .testTarget(name: "atstTests", dependencies: ["atst"])
    ]
)
