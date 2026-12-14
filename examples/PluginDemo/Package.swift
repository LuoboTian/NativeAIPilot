// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PluginDemo",
    platforms: [.macOS(.v12), .iOS(.v15)],
    dependencies: [.package(name: "NativeAIPilot", path: "../..")],
    targets: [
        .executableTarget(
            name: "PluginDemo",
            dependencies: [.product(name: "NAPCore", package: "NativeAIPilot")],
            plugins: [.plugin(name: "NAPPlugin", package: "NativeAIPilot")]
        )
    ]
)
