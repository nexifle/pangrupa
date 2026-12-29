// Pangrupa — the desktop entry point.
//
// One window, one view-model (`AppModel`), one shell (`AppShell`). The window
// scene is the only platform-shaped part of the app: a native SwiftUI shell can
// replace this file without touching `PangrupaUI`.
//
// Launch flags (all optional):
//   --demo              seed the sample part through the offline provider
//   --preview <state>   open in one screenshot state: empty, chat, running,
//                       model, settings, narrow, light, dark, error, attach,
//                       busy, saved
//   --reduce-motion     turn off pulses, auto-rotate and cross-fades
//
// Configuration lives in the workspace settings (`Workspace.settings`); nothing
// here reads an environment variable except the data directory the harness
// points at.

import DefaultBackend
import Foundation
import PangrupaCore
import PangrupaDesign
import PangrupaUI
import SwiftCrossUI

@main
struct PangrupaApp: App {
    @State private var model: AppModel

    /// The toolkit may initialise the scene type more than once (it rebuilds the
    /// app graph). The workspace, the view-model and the preview seeding belong
    /// to the process: building a second `AppModel` would leave the shell
    /// observing a fresh, empty model while the preview seeded the first one.
    private struct Boot {
        let model: AppModel
        let flags: LaunchFlags
    }

    private nonisolated(unsafe) static var boot: Boot?

    init() {
        if let boot = Self.boot {
            _model = State(wrappedValue: boot.model)
            return
        }

        let flags = LaunchFlags.parse(CommandLine.arguments)
        let paths = AppPaths(environment: ProcessInfo.processInfo.environment)

        // Before GTK or Pango initialises: point fontconfig at the bundled Inter.
        FontSetup.install(dataDirectory: paths.dataDir)

        let workspace: Workspace
        if flags.wantsDemo {
            // Offline: the demo provider answers with a canned reply and the
            // real engine builds the part.
            workspace = Workspace(paths: paths, transport: DemoTransport())
        } else {
            workspace = Workspace(paths: paths)
        }
        guard workspace.hasPersistentStore else {
            FileHandle.standardError.write(Data("The journal is unavailable or in use by another application.\n".utf8))
            exit(1)
        }

        let model = AppModel(workspace: workspace, reduceMotion: flags.reduceMotion)
        Self.boot = Boot(model: model, flags: flags)
        _model = State(wrappedValue: model)

        if flags.preview != nil {
            // Seeding runs a real turn, which is async: it happens once the
            // window is up, then the shell is told to reload.
            Task { @MainActor in
                await DemoSupport.prepare(
                    state: flags.preview, model: model, workspace: workspace)
            }
        }
    }

    var body: some Scene {
        Window("Pangrupa", id: "pangrupa") {
            AppShell(model: model)
                .colorScheme(model.isDark ? .dark : .light)
                .preferredColorScheme(model.isDark ? .dark : .light)
        }
        .defaultSize(width: 1440, height: 900)
        .defaultLaunchBehavior(.presented)
    }
}
