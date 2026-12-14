// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NativeAIPilot",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "NAPCore", targets: ["NAPCore"])],
    targets: [.target(name: "NAPCore", path: "sdk/ios/NAPCore")]
)
