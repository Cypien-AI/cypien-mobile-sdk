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
        .package(url: "https://github.com/firebase/firebase-ios-sdk.git", from: "10.0.0"),
    ],
    targets: [
        .target(
            name: "CypienSDK",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "FirebaseAnalytics", package: "firebase-ios-sdk"),
            ],
            path: "Sources/CypienSDK"
        ),
    ]
)
