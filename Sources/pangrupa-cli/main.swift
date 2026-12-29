// Pangrupa — the headless CLI entry point.
//
// Everything lives in `CLI` (Commands.swift) and `PangrupaCLIKit`, so this file
// is nothing but the process boundary: parse argv, run one command, exit with
// its status.

import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
import PangrupaCLIKit

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

exit(CLI.run(arguments: Array(CommandLine.arguments.dropFirst())))
