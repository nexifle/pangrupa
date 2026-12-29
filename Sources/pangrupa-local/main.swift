import Foundation
import PangrupaCLIKit
import PangrupaServer

let arguments = Array(CommandLine.arguments.dropFirst())
let alias = URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent == "pangrupa-cli"
if arguments == ["--cad-worker"] {
    exit(CADWorker.run())
} else if !alias && (arguments.isEmpty || arguments.first == "serve") {
    exit(await LocalServer.run(Array(arguments.dropFirst())))
} else {
    exit(CLI.run(arguments: arguments))
}
