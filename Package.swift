// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NativeAIPilot",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .plugin(name: "NAPPlugin", targets: ["NAPPlugin"]),
        .library(name: "PilotDebug", targets: ["PilotDebug"]),
        .library(name: "NAPCore", targets: ["NAPCore"]),
        .library(name: "PilotAI", targets: ["PilotAI"]),
        .library(name: "PilotChat", targets: ["PilotChat"]),
        .library(name: "PilotNLU", targets: ["PilotNLU"]),
        .library(name: "PilotSpeech", targets: ["PilotSpeech"])
    ],
    targets: [
        .plugin(name: "NAPPlugin", capability: .buildTool()),
        .target(name: "PilotDebugRuntime", path: "sdk/ios/PilotDebugRuntime"),
        .target(name: "PilotDebug", dependencies: ["PilotDebugRuntime"], path: "sdk/ios/PilotDebug"),
        .target(name: "NAPCore", path: "sdk/ios/NAPCore"),
        .target(name: "PilotAI", dependencies: ["NAPCore"], path: "sdk/ios/PilotAI"),
        .target(name: "PilotChat", dependencies: ["PilotAI"], path: "sdk/ios/PilotChat"),
        .target(name: "PilotNLU", path: "sdk/ios/PilotNLU"),
        .target(name: "PilotSpeech", path: "sdk/ios/PilotSpeech", linkerSettings: [
            .linkedFramework("Speech", .when(platforms: [.iOS])),
            .linkedFramework("AVFoundation", .when(platforms: [.iOS]))
        ])
    ]
)
