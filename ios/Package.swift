// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CypienSDK",
    platforms: [
        .iOS(.v13)
    ],
    products: [
        .library(
            name: "CypienSDK",
            targets: ["CypienSDK"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "6.0.0"),
    ],
    targets: [
        .target(
            name: "CypienSDK",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Sources/CypienSDK"
        ),
        .testTarget(
            name: "CypienSDKTests",
            dependencies: ["CypienSDK"],
            path: "Tests/CypienSDKTests"
        ),
    ]
)
