// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StreamMocks",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "StreamMocks", targets: ["StreamMocks"])],
    targets: [
        .target(name: "AccountSDK"),
        .target(name: "NetworkSDK"),
        .target(name: "CacheSDK"),
        .target(name: "FeedSDK"),
        .target(name: "PlayerSDK"),
        .target(name: "StreamMocks", dependencies: [
            "AccountSDK", "NetworkSDK", "CacheSDK", "FeedSDK", "PlayerSDK"
        ]),
        .testTarget(name: "StreamMocksTests", dependencies: ["StreamMocks"])
    ]
)
