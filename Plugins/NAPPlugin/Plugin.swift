import PackagePlugin
import Foundation

@main
struct NAPPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let source = target as? SourceModuleTarget else { return [] }
        return try commands(in: context.pluginWorkDirectory, inputs: source.sourceFiles.map(\.path))
    }

    func commands(in work: Path, inputs: [Path]) throws -> [Command] {
        let sources = inputs.filter { $0.extension == "swift" }.sorted { $0.string < $1.string }
        let root = Path(#filePath).removingLastComponent().removingLastComponent().removingLastComponent()
        let folder = root.appending(["tools", "swift-plugin"])
        let driver = folder.appending("run.sh")
        let generator = folder.appending("Generate.swift")
        let output = work.appending("NAPBindings.generated.swift")
        return [.buildCommand(
            displayName: "Generate NativeAIPilot bindings",
            executable: Path("/bin/bash"),
            arguments: [driver.string, generator.string, output.string] + sources.map(\.string),
            inputFiles: [driver, generator] + sources,
            outputFiles: [output]
        )]
    }
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin
extension NAPPlugin: XcodeBuildToolPlugin {
    func createBuildCommands(context: XcodePluginContext, target: XcodeTarget) throws -> [Command] {
        try commands(in: context.pluginWorkDirectory, inputs: target.inputFiles.map(\.path))
    }
}
#endif
