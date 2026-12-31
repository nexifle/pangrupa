import Foundation
import PangrupaCLIKit
import PangrupaServer
#if os(Windows)
import WinSDK
#endif

let arguments = Array(CommandLine.arguments.dropFirst())
let alias = PangrupaProduct.cliName == PangrupaProduct.cliAlias
if arguments == ["--cad-worker"] {
    exit(CADWorker.run())
} else if !alias && (arguments.isEmpty || arguments.first == "serve") {
    #if os(Windows)
    // Explorer allocates a console for this CLI executable. Never detach from
    // an existing terminal or affect explicit server/CLI invocations.
    var pid: DWORD = 0
    if arguments.isEmpty && GetConsoleProcessList(&pid, 1) == 1 && pid == GetCurrentProcessId() {
        FreeConsole()
    }
    #endif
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
