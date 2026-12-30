import Foundation
import PangrupaCLIKit
import PangrupaServer

let arguments = Array(CommandLine.arguments.dropFirst())
let alias = URL(fileURLWithPath: CommandLine.arguments[0]).deletingPathExtension().lastPathComponent.lowercased() == "pangrupa-cli"
if arguments == ["--cad-worker"] {
    exit(CADWorker.run())
} else if !alias && (arguments.isEmpty || arguments.first == "serve") {
    exit(await LocalServer.run(Array(arguments.dropFirst())))
} else {
    if !alias && (arguments == ["--help"] || arguments == ["-h"]) {
        print("Start Local without arguments, or use `\(PangrupaProduct.cliName) serve --help` for server options.\n")
    }
    exit(CLI.run(arguments: arguments, backend: LocalCLI()))
}
