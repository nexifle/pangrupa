import Foundation
import PackagePlugin

@main
struct EmbedAssets: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let skills = target.name == "PangrupaCore"
        let root = skills ? target.directory.appending("Resources") : context.package.directory.appending("Web/dist/local")
        let output = context.pluginWorkDirectory.appending("EmbeddedAssets.swift")
        let fm = FileManager.default
        // An ordinary desktop/test build need not have Node or a built Web app.
        let paths = fm.fileExists(atPath: root.string) ? try fm.subpathsOfDirectory(atPath: root.string) : []
        #if os(Windows)
        let normalized = paths.map { $0.replacingOccurrences(of: "\\", with: "/") }
        #else
        let normalized = paths
        #endif
        let names = normalized.filter { name in
            let ext = (name as NSString).pathExtension.lowercased()
            return !name.split(separator: "/").contains(where: { $0.hasPrefix(".") }) &&
                (skills ? (name == "Prompts/Base.md" || (name.hasPrefix("Skills/") && ext == "md")) : ["html", "css", "js", "png", "svg", "woff2", "ttf", "ico", "txt", "wgsl", "webmanifest"].contains(ext))
        }.sorted()
        return [.buildCommand(
            displayName: "Embed \(names.count) assets in \(target.name)",
            executable: try context.tool(named: "PangrupaAssetCompiler").path,
            arguments: [output.string, root.string] + names,
            inputFiles: names.map { root.appending($0) }, outputFiles: [output])]
    }
}
