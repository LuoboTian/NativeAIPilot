// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NativeAIPilot",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "NAPCore", targets: ["NAPCore"]),
        .library(name: "PilotNLU", targets: ["PilotNLU"])
    ],
    targets: [
        .target(name: "NAPCore", path: "sdk/ios/NAPCore"),
        .target(name: "PilotNLU", path: "sdk/ios/PilotNLU")
    ]
)
