// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CypienSDK",
    platforms: [
        .iOS(.v14)
    ],
    products: [
        .library(
            name: "CypienSDK",
            type: .dynamic,
            targets: ["CypienSDK"]
        ),
    ],
    targets: [
        .target(
            name: "CypienSDK",
            path: "ios/Sources/CypienSDK",
            exclude: ["PrivacyInfo.xcprivacy"]
        ),
        .testTarget(
            name: "CypienSDKTests",
            dependencies: ["CypienSDK"],
            path: "ios/Tests/CypienSDKTests"
        ),
    ]
)
