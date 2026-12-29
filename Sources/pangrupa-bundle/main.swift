// Pangrupa — `pangrupa-bundle`: generates the release assets from Swift.
//
// Three commands, each writing files and nothing else:
//   icons    the app icon PNG set (16 … 512 px) from the Pangrupa emblem
//   desktop  a freedesktop `.desktop` entry that launches the app
//   plist    the macOS `Info.plist` of `Pangrupa.app`
//
// The drawing lives in `PangrupaDesign.Emblem` (the same emblem the app shows),
// the encoder in `PangrupaGeometry.PNG`: no external tool takes part.

import Foundation
import PangrupaCLIKit
import PangrupaGeometry

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

exit(BundleTool.run(arguments: Array(CommandLine.arguments.dropFirst())))
