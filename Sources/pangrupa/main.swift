import Foundation
import PangrupaCLIKit
import PangrupaServer

let arguments = Array(CommandLine.arguments.dropFirst())
let alias = PangrupaProduct.cliName == PangrupaProduct.cliAlias
if arguments == ["--cad-worker"] {
    exit(CADWorker.run())
} else if !alias && (arguments.isEmpty || arguments.first == "serve") {
    #if os(macOS)
    // AppKit can stop a run-loop pass while the server is still serving.
    // Only the server task should decide when the process exits.
    Task {
        exit(await LocalServer.run(Array(arguments.dropFirst())))
    }
    RunLoop.main.run()
    #else
    exit(await LocalServer.run(Array(arguments.dropFirst())))
    #endif
} else {
    if !alias && (arguments == ["--help"] || arguments == ["-h"]) {
        print("Start Local without arguments, or use `\(PangrupaProduct.cliName) serve --help` for server options.\n")
    }
    exit(CLI.run(arguments: arguments, backend: LocalCLI()))
}
