// Pangrupa — the headless CLI commands.
//
// Thin on purpose: every command parses its arguments, calls the same library
// code the app calls (`Workspace`, `ScriptCadEngine`, `MeshProfiler`,
// `MeshRaster`, `SettingsStore`) and prints the result. No business logic of
// its own.

import Foundation
import Dispatch
import PangrupaCore
import PangrupaGeometry
import PangrupaScript

// MARK: - Output & errors

enum Output {
    static func out(_ text: String = "") {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }

    static func err(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}

/// A command failure: the message goes to stderr, the process exits `code`.
struct CLIError: Error {
    let message: String
    let code: Int32

    static func failure(_ message: String) -> CLIError { CLIError(message: message, code: 1) }
    static func usage(_ message: String) -> CLIError { CLIError(message: message, code: 2) }
}

// `ArtifactFiles` and the JSON documents live in PangrupaCLIKit (CLIJSON.swift)
// so the tests can pin the key set a consumer script reads.

/// What one `ask` produced, split into the two streams and an exit status.
struct AskOutcome: Sendable {
    var status: Int32 = 0
    var stdout: String = ""
    var stderr: String = ""
}

/// The one-shot CLI entry point is synchronous. Inherit its task-local backend
/// and publish the result only after the async command has finished.
private final class ResultBox<Value: Sendable>: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var result: Result<Value, Error>?

    static func wait(_ action: @escaping @Sendable () async throws -> Value) throws -> Value {
        let box = ResultBox()
        Task {
            do { box.result = .success(try await action()) }
            catch { box.result = .failure(error) }
            box.done.signal()
        }
        box.done.wait()
        return try box.result!.get()
    }
}

// MARK: - The CLI

public enum CLI {
    @TaskLocal private static var backend: (any CLIBackend)?
    private static var paths: AppPaths { backend?.paths ?? AppPaths() }

    public static func run(arguments: [String], backend: any CLIBackend) -> Int32 {
        $backend.withValue(backend) { run(arguments: arguments) }
    }
    /// Run one command line and return the exit status.
    public static func run(arguments: [String]) -> Int32 {
        guard let command = arguments.first else {
            Output.err(Help.root)
            return 2
        }
        let rest = Array(arguments.dropFirst())
        do {
            switch command {
            case "run": return try commandRun(rest)
            case "ask": return try commandAsk(rest)
            case "models": return try commandModels(rest)
            case "profile": return try commandProfile(rest)
            case "render": return try commandRender(rest)
            case "sessions": return try commandSessions(rest)
            case "show": return try commandShow(rest)
            case "settings": return try commandSettings(rest)
            case "doctor": return try commandDoctor(rest)
            case "help", "--help", "-h":
                Output.out(Help.root)
                return 0
            case "--version", "-V", "version":
                Output.out("\(PangrupaProduct.cliName) \(PangrupaProduct.version)")
                return 0
            default:
                throw CLIError.usage("unknown command \"\(command)\"")
            }
        } catch let usage as CLIUsage {
            Output.err("\(PangrupaProduct.cliName) \(command): \(usage.message)")
            Output.err("Run `\(PangrupaProduct.cliName) \(command) --help` for the options.")
            return 2
        } catch let error as CLIError {
            Output.err("\(PangrupaProduct.cliName) \(command): \(error.message)")
            return error.code
        } catch {
            Output.err("\(PangrupaProduct.cliName) \(command): \(describe(error))")
            return 1
        }
    }

    // MARK: run

    static func commandRun(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(
            argv, valueOptions: ["out", "name"], flagOptions: ["stdin", "json"])
        if parsed.flag("help") {
            Output.out(Help.run)
            return 0
        }

        // The script: a file, or standard input.
        let source: String
        let defaultName: String
        if parsed.flag("stdin") {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard let text = String(data: data, encoding: .utf8),
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw CLIError.failure("no script on standard input") }
            source = text
            defaultName = parsed.positional(0) ?? "stdin"
        } else {
            let raw = try parsed.requiredPositional(0, "a script path (or --stdin)")
            let url = fileURL(raw)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CLIError.failure("no such file: \(url.path)")
            }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                throw CLIError.failure("could not read \(url.path) as UTF-8 text")
            }
            source = text
            defaultName = url.deletingPathExtension().lastPathComponent
        }
        let name = parsed.value("name") ?? defaultName
        let outDir = fileURL(parsed.value("out") ?? ".").standardizedFileURL

        let settings = SettingsStore(url: paths.settingsURL).load()
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-run-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let engine = ScriptCadEngine(
            modelsDir: scratch, timeoutSeconds: max(1, settings.execTimeoutSeconds), dialect: "pgs")
        let run = engine.execute(code: source, ownerID: "cli")
        guard run.ok, let artifacts = run.artifacts else {
            throw CLIError.failure(runFailure(run))
        }

        let produced = ArtifactFiles(
            stl: artifacts.stl, step: artifacts.step, glb: artifacts.glb,
            threeMF: artifacts.threeMF, pgs: artifacts.script)
        let files = try copy(produced, into: outDir)
        let figures = run.mesh ?? MeshFigures(triangles: 0, bboxMM: [], volumeMM3: 0)

        if parsed.flag("json") {
            Output.out(
                CLIFormat.json([
                    "ok": .bool(true),
                    "name": .string(name),
                    "triangles": .number(Double(figures.triangles)),
                    "bbox_mm": .array(figures.bboxMM.map { .number($0) }),
                    "volume_mm3": .number(figures.volumeMM3),
                    "exec_ms": .number(Double(run.execMS)),
                    "guides": .number(Double(run.guides.count)),
                    "files": files.json,
                ]))
            return 0
        }

        Output.out("\(name) — \(figures.triangles) triangles")
        var rows: [(String, String)] = [
            ("bbox", CLIFormat.millimetres(figures.bboxMM)),
            ("volume", CLIFormat.number(figures.volumeMM3) + " mm³"),
            ("engine", "\(run.execMS) ms"),
        ]
        // Guides are display-only: they never change STL/STEP/GLB, so the row
        // only appears when the script drew some.
        if !run.guides.isEmpty {
            rows.append(("guides", "\(run.guides.count) (display-only, never exported)"))
        }
        rows.append(("wrote", "\(files.rows.count) files in \(outDir.path)"))
        Output.out(CLIFormat.pairs(rows))
        Output.out("")
        Output.out(CLIFormat.pairs(files.rows))
        return 0
    }

    private static var discovery: ModelDiscovery {
        ModelDiscovery(scratch: paths.dataDir.appendingPathComponent("acp", isDirectory: true))
    }

    static func commandModels(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(argv, valueOptions: [], flagOptions: ["json"])
        if parsed.flag("help") { Output.out(Help.models); return 0 }
        guard parsed.positionals.isEmpty else { throw CLIUsage("models takes no arguments") }
        let store = SettingsStore(url: paths.settingsURL)
        var settings = store.load()
        settings.llm.apiKey = store.resolveAPIKey(settings)
        let models = try ResultBox.wait { [settings] in
            do { return try await discovery.list(settings) }
            catch { throw CLIError.failure(error.localizedDescription) }
        }
        Output.out(try CLIModels.format(models, json: parsed.flag("json")))
        return 0
    }
    // MARK: ask

    static func commandAsk(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(
            argv, valueOptions: ["out", "session"] + CLIModels.flags,
            flagOptions: ["new", "offline-demo", "json", "verbose"])
        if parsed.flag("help") {
            Output.out(Help.ask)
            return 0
        }
        let prompt = try parsed.requiredPositional(0, "a prompt (in quotes)")
        let sessionID = parsed.value("session")
        if sessionID != nil && parsed.flag("new") {
            throw CLIError.usage("give either --session or --new, not both")
        }

        let overrides = try CLIModels(parsed)
        let offline = parsed.flag("offline-demo")
        let verbose = parsed.flag("verbose")
        let outArg = parsed.value("out")
        let jsonOut = parsed.flag("json")

        let outcome = try ResultBox.wait {
            try await runAsk(prompt: prompt, sessionID: sessionID, offline: offline, outArg: outArg,
                             jsonOut: jsonOut, verbose: verbose, overrides: overrides)
        }
        if !outcome.stdout.isEmpty { Output.out(outcome.stdout) }
        if !outcome.stderr.isEmpty {
            Output.err("\(PangrupaProduct.cliName) ask: " + outcome.stderr)
        }
        return outcome.status
    }

    /// The async half of `ask`: one `Workspace.send` plus the reporting.
    private static func runAsk(
        prompt: String, sessionID: String?, offline: Bool, outArg: String?, jsonOut: Bool,
        verbose: Bool, overrides: CLIModels
    ) async throws -> AskOutcome {
        let environment = ProcessInfo.processInfo.environment

        // Offline mode never opens the user's credentials, runs an ACP profile or writes a settings copy.
        let settingsStore: SettingsStore
        let transport: LLMTransport?
        if offline {
            settingsStore = SettingsStore(
                url: paths.dataDir.appendingPathComponent(UUID().uuidString),
                environment: ["PANGRUPA_API_KEY": "offline-demo"])
            transport = OfflineDemoTransport()
        } else {
            settingsStore = SettingsStore(url: paths.settingsURL, environment: environment)
            // `nil` means Core's own HTTP transport — the same one the app uses.
            transport = nil
        }

        let transaction = try backend?.open(id: sessionID, writing: true, settings: settingsStore, transport: transport)
        let workspace = transaction?.workspace ?? Workspace(paths: paths, settingsStore: settingsStore, transport: transport)
        guard transaction != nil || workspace.hasPersistentStore else { throw CLIError.failure("Journal locked or unavailable.") }
        if !overrides.isEmpty {
            workspace.useProcessSettings(try await overrides.apply(workspace.settings, using: discovery))
        }

        let session: PartSession
        if let sessionID = sessionID ?? transaction?.id {
            guard let existing = workspace.session(id: sessionID) else {
                throw CLIError.failure("no such part: \(sessionID) (see `\(PangrupaProduct.cliName) sessions`)")
            }
            session = existing
        } else {
            session = workspace.newSession(title: "")
        }

        let events: @Sendable (TurnEvent) -> Void = { event in
            guard verbose else { return }
            Output.err("· " + eventLine(event))
        }
        let result = await workspace.send(sessionID: session.id, message: prompt, onEvent: events)
        try transaction?.commit(result)

        // Where the artifacts live for this run.
        let workspaceFiles = ArtifactFiles(
            stl: result.artifacts?.stl.map { URL(fileURLWithPath: $0) },
            step: result.artifacts?.step.map { URL(fileURLWithPath: $0) },
            glb: result.artifacts?.glb.map { URL(fileURLWithPath: $0) },
            threeMF: result.artifacts.flatMap { workspace.modelFileURL(modelID: $0.modelID, filename: "model.3mf") },
            pgs: result.artifacts?.script.map { URL(fileURLWithPath: $0) })
        var files = workspaceFiles
        if let outArg, result.ok, result.artifacts != nil {
            files = try copy(workspaceFiles, into: fileURL(outArg).standardizedFileURL)
        }

        let figures = result.mesh ?? MeshFigures(triangles: 0, bboxMM: [], volumeMM3: 0)
        let failed = !result.ok
        let failureText: String = {
            guard let error = result.error else { return "the turn did not produce a model" }
            var lines = [error]
            if let detail = result.errorDetail, !detail.isEmpty, detail != error {
                lines.append(detail)
            }
            // The `acp` provider needs no key at all, so the hint must never
            // appear for it even if Core ever words a failure the same way.
            if error == LLMClient.missingKeyMessage,
                SettingsValidation.providerRequiresAPIKey(settingsStore.load().llm.provider)
            {
                lines.append(
                    "add one in the app's Settings, or `\(PangrupaProduct.cliName) settings set apiKey -`; `--offline-demo` runs without one"
                )
            }
            return lines.joined(separator: "\n")
        }()

        if jsonOut {
            let payload = TurnJSON.ask(result, files: files)
            return AskOutcome(
                status: failed ? 1 : 0, stdout: CLIFormat.json(payload),
                stderr: failed ? failureText : "")
        }

        var lines: [String] = []
        lines.append(
            CLIFormat.pairs(
                [
                    ("session", result.sessionID),
                    ("model", result.meta.model + (result.meta.vision ? " (vision)" : "")),
                    ("repaired", result.repaired ? "yes, round \(result.repairRounds)" : "no"),
                ], indent: 0))
        lines.append("")
        let prose = proseOf(result.reply)
        if !prose.isEmpty {
            lines.append(prose)
            lines.append("")
        }
        if let code = result.code, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("script:")
            lines.append(CLIFormat.indent(code.trimmingCharacters(in: .whitespacesAndNewlines)))
            lines.append("")
        }
        if result.codeMissing {
            lines.append("No model was built: the reply contains no script.")
        } else if !failed {
            lines.append(
                CLIFormat.pairs(
                    [
                        ("triangles", String(figures.triangles)),
                        ("bbox", CLIFormat.millimetres(figures.bboxMM)),
                        ("volume", CLIFormat.number(figures.volumeMM3) + " mm³"),
                        ("timing", "llm \(result.meta.llmMS) ms · engine \(result.meta.execMS) ms"),
                    ], indent: 0))
        }
        if !files.rows.isEmpty {
            lines.append("")
            lines.append(CLIFormat.pairs(files.rows, indent: 0))
        }
        return AskOutcome(
            status: failed ? 1 : 0, stdout: lines.joined(separator: "\n"),
            stderr: failed ? failureText : "")
    }

    // MARK: profile

    static func commandProfile(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(argv, valueOptions: [], flagOptions: ["json"])
        if parsed.flag("help") {
            Output.out(Help.profile)
            return 0
        }
        let raw = try parsed.requiredPositional(0, "an STL file")
        let url = fileURL(raw)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CLIError.failure("no such file: \(url.path)")
        }
        let data = try Data(contentsOf: url)
        let mesh: Mesh
        do {
            mesh = try STLImport.load(data)
        } catch {
            throw CLIError.failure("could not read \(url.lastPathComponent): \(describe(error))")
        }
        let profile = MeshProfiler.profile(mesh)

        if parsed.flag("json") {
            Output.out(CLIFormat.json(profileValue(profile)))
            return 0
        }

        let stats = profile.stats
        Output.out(url.path)
        var rows: [(String, String)] = [
            ("file size", CLIFormat.bytes(data.count)),
            ("triangles", String(stats.triangles)),
            ("vertices", String(stats.vertices)),
            ("bbox min", CLIFormat.millimetres(stats.bboxMin)),
            ("bbox max", CLIFormat.millimetres(stats.bboxMax)),
            ("size", CLIFormat.millimetres(stats.bboxSize)),
            ("volume", CLIFormat.number(stats.volume) + " mm³"),
            ("area", CLIFormat.number(stats.area) + " mm²"),
            ("watertight", stats.watertight ? "yes" : "no"),
            ("bodies", String(stats.components)),
        ]
        if let faces = stats.faceTypes, !faces.isEmpty {
            let parts = faces.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
            rows.append(("faces", parts.joined(separator: ", ")))
        }
        rows.append(("sections", String(profile.sections.count)))
        rows.append(("renders", String(profile.renders.count)))
        Output.out(CLIFormat.pairs(rows))
        Output.out("")
        Output.out("--- prompt block ---")
        Output.out(MeshPromptBlock.format(name: url.lastPathComponent, profile: profile))
        return 0
    }

    // MARK: render

    static func commandRender(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(
            argv, valueOptions: ["out", "width", "height", "azimuth", "elevation", "zoom", "ortho"],
            flagOptions: [])
        if parsed.flag("help") {
            Output.out(Help.render)
            return 0
        }
        let raw = try parsed.requiredPositional(0, "a script or an STL file")
        let outPath = try parsed.requiredValue("out", "a PNG path")
        let width = try parsed.int("width") ?? 900
        let height = try parsed.int("height") ?? 675
        let azimuth = try parsed.double("azimuth") ?? 35
        let elevation = try parsed.double("elevation") ?? 25
        let zoom = try parsed.double("zoom") ?? 1
        guard width > 0, height > 0, width <= 8192, height <= 8192 else {
            throw CLIError.usage("--width and --height must be between 1 and 8192")
        }
        guard zoom > 0 else { throw CLIError.usage("--zoom must be greater than 0") }

        let url = fileURL(raw)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CLIError.failure("no such file: \(url.path)")
        }
        let mesh: Mesh
        if url.pathExtension.lowercased() == "stl" {
            let data = try Data(contentsOf: url)
            do {
                mesh = try STLImport.load(data)
            } catch {
                throw CLIError.failure(
                    "could not read \(url.lastPathComponent): \(describe(error))")
            }
        } else {
            let source = try String(contentsOf: url, encoding: .utf8)
            let settings = SettingsStore(url: paths.settingsURL).load()
            do {
                mesh = try ScriptEngine.run(
                    source, timeoutSeconds: max(1, settings.execTimeoutSeconds)).mesh
            } catch {
                throw CLIError.failure(describe(error))
            }
        }
        guard !mesh.triangles.isEmpty else {
            throw CLIError.failure("\(url.lastPathComponent) produced an empty mesh")
        }

        let camera = OrbitCamera(
            azimuthDegrees: azimuth, elevationDegrees: elevation, zoom: zoom,
            target: mesh.bbox.center)
        let image = MeshRaster.render(
            mesh: mesh, camera: camera, width: width, height: height, style: .standard)
        let outURL = fileURL(outPath).standardizedFileURL
        try write(image.pngData(), to: outURL)

        var rows: [(String, String)] = [
            ("model", url.path),
            ("image", "\(width) x \(height) px"),
            ("preview", outURL.path),
        ]

        if let ortho = parsed.value("ortho") {
            let dir = fileURL(ortho).standardizedFileURL
            let names = ["front", "top", "right", "iso"]
            for (index, data) in MeshRaster.orthographicViews(mesh: mesh).enumerated() {
                let name = index < names.count ? names[index] : "view-\(index)"
                let target = dir.appendingPathComponent("\(name).png")
                try write(data, to: target)
                rows.append(("\(name)", target.path))
            }
        }
        Output.out(CLIFormat.pairs(rows))
        return 0
    }

    // MARK: sessions

    private static func reader(id: String?) throws -> Workspace {
        if let backend { return try backend.open(id: id, writing: false, settings: nil, transport: nil).workspace }
        let workspace = Workspace(paths: paths)
        guard workspace.hasPersistentStore else { throw CLIError.failure("Journal locked or unavailable.") }
        return workspace
    }
    static func commandSessions(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(argv, valueOptions: [], flagOptions: ["json"])
        if parsed.flag("help") {
            Output.out(Help.sessions)
            return 0
        }
        let workspace = try reader(id: nil)
        let sessions = workspace.sessions().sorted { $0.updatedAt > $1.updatedAt }

        if parsed.flag("json") {
            let items: [JSONValue] = sessions.map { session in
                let messages = workspace.messages(sessionID: session.id)
                let model = workspace.latestModel(sessionID: session.id)
                return [
                    "id": .string(session.id),
                    "title": .string(session.title),
                    "created_at": .string(Timestamps.string(from: session.insertedAt)),
                    "updated_at": .string(Timestamps.string(from: session.updatedAt)),
                    "messages": .number(Double(messages.count)),
                    "latest_model": model.map { modelValue($0) } ?? .null,
                ]
            }
            Output.out(CLIFormat.json(.array(items)))
            return 0
        }

        if sessions.isEmpty {
            Output.out("No parts yet. Start one with `\(PangrupaProduct.cliName) ask \"…\"`.")
            return 0
        }
        Output.out(
            "\(sessions.count) part\(sessions.count == 1 ? "" : "s") in \(workspace.paths.dataDir.path)"
        )
        for session in sessions {
            let messages = workspace.messages(sessionID: session.id)
            let model = workspace.latestModel(sessionID: session.id)
            var line = session.id
            line += "  " + CLIFormat.timestamp(session.updatedAt)
            line += "  " + String(format: "%2d msgs", messages.count)
            if let model {
                line += "  " + "\(model.mesh.triangles) tri"
                line += "  " + CLIFormat.millimetres(model.mesh.bboxMM)
            } else {
                line += "  no model"
            }
            let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { line += "  " + title }
            Output.out(line)
        }
        return 0
    }

    // MARK: show

    static func commandShow(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(argv, valueOptions: [], flagOptions: ["json"])
        if parsed.flag("help") {
            Output.out(Help.show)
            return 0
        }
        let id = try parsed.requiredPositional(
            0, "a part id (see `\(PangrupaProduct.cliName) sessions`)")
        let local = try backend?.open(id: id, writing: false, settings: nil, transport: nil)
        let workspace = try local?.workspace ?? reader(id: id)
        guard let session = workspace.session(id: id) else {
            throw CLIError.failure(
                "no such part: \(id) (see `\(PangrupaProduct.cliName) sessions`)")
        }
        let messages = workspace.messages(sessionID: session.id)
        let model = workspace.latestModel(sessionID: session.id)
        let files = ArtifactFiles(
            stl: model.flatMap { workspace.modelFileURL(modelID: $0.id, filename: "model.stl") },
            step: model.flatMap { workspace.modelFileURL(modelID: $0.id, filename: "model.step") },
            glb: model.flatMap { workspace.modelFileURL(modelID: $0.id, filename: "model.glb") },
            threeMF: model.flatMap { workspace.modelFileURL(modelID: $0.id, filename: "model.3mf") },
            pgs: model.flatMap { workspace.modelFileURL(modelID: $0.id, filename: "model.pgs") })

        if parsed.flag("json") {
            var payload: [String: JSONValue] = [
                "session": sessionValue(session),
                "messages": .array(messages.map(messageValue)),
                "model": model.map { modelValue($0) } ?? .null,
                "model_id": model.map { .string($0.id) } ?? .null,
                "files": files.json,
                "artifacts": TurnJSON.artifacts(modelID: model?.id, files: files),
            ]
            if let source = local?.script { payload["script"] = .string(source) }
            Output.out(CLIFormat.json(.object(payload)))
            return 0
        }

        Output.out(
            CLIFormat.pairs([
                ("part", session.id),
                ("title", session.title.isEmpty ? "(untitled)" : session.title),
                ("created", CLIFormat.timestamp(session.insertedAt)),
                ("updated", CLIFormat.timestamp(session.updatedAt)),
                ("messages", String(messages.count)),
            ]))
        if let script = local?.script, !script.isEmpty, !messages.contains(where: { $0.code == script }) {
            Output.out("script:\n" + CLIFormat.indent(script))
        }
        for message in messages {
            Output.out("")
            Output.out(
                "#\(message.seq) \(message.role.rawValue)  \(CLIFormat.timestamp(message.insertedAt))"
            )
            let body = message.role == .assistant ? proseOf(message.content) : message.content
            if !body.isEmpty {
                Output.out(CLIFormat.indent(body))
            }
            if let code = message.code, !code.isEmpty {
                Output.out("  script:")
                Output.out(CLIFormat.indent(code, spaces: 4))
            }
            let meta = message.meta
            var flags: [String] = []
            if let used = meta["model"]?.stringValue, !used.isEmpty { flags.append("model=\(used)") }
            if meta["repaired"]?.boolValue == true {
                flags.append("repaired=\(meta["repair_rounds"]?.intValue ?? 0)")
            }
            if let llm = meta["llm_ms"]?.intValue { flags.append("llm_ms=\(llm)") }
            if let exec = meta["exec_ms"]?.intValue { flags.append("exec_ms=\(exec)") }
            if let error = meta["error"]?.stringValue, !error.isEmpty {
                flags.append("error=\(error)")
            }
            if !flags.isEmpty {
                Output.out("  " + flags.joined(separator: " "))
            }
        }
        if let model {
            Output.out("")
            Output.out("model  \(model.id)")
            Output.out(
                CLIFormat.pairs([
                    ("triangles", String(model.mesh.triangles)),
                    ("bbox", CLIFormat.millimetres(model.mesh.bboxMM)),
                    ("volume", CLIFormat.number(model.mesh.volumeMM3) + " mm³"),
                    ("built", CLIFormat.timestamp(model.insertedAt)),
                ]))
            if !files.rows.isEmpty {
                Output.out(CLIFormat.pairs(files.rows))
            }
        }
        return 0
    }

    // MARK: settings

    static func commandSettings(_ argv: [String]) throws -> Int32 {
        let lock = ["set", "migrate"].contains(argv.first ?? "") ? try backend?.lockSettings() : nil
        defer { withExtendedLifetime(lock) {} }
        let store = SettingsStore(url: paths.settingsURL)

        if argv.first == "migrate" {
            guard argv == ["migrate", "--yes"] else { throw CLIUsage("Confirm secure key migration with settings migrate --yes") }
            do { try store.migrate(consent: true) }
            catch { throw CLIError.failure("Could not verify secure storage. Source unchanged.") }
            Output.out("No plaintext API key remains in settings.")
            return 0
        }
        // `settings set <key> <value>`: the value is taken verbatim, so keys and
        // base URLs need no quoting tricks.
        if argv.first == "set" {
            let rest = Array(argv.dropFirst())
            if rest.contains("--help") || rest.contains("-h") {
                Output.out(Help.settings)
                return 0
            }
            guard let rawKey = rest.first else {
                throw CLIUsage("settings set needs a key and a value")
            }
            guard rest.count >= 2 else {
                throw CLIUsage("settings set \(rawKey) needs a value")
            }
            guard let key = SettingsKey.parse(rawKey) else {
                let known = SettingsKey.allCases.map { $0.rawValue }.joined(separator: ", ")
                throw CLIUsage("unknown settings key \"\(rawKey)\"; known keys: \(known)")
            }
            var value = rest.dropFirst().joined(separator: " ")
            if key == .apiKey && value == "-" {
                guard let input = readLine() else { throw CLIUsage("Expected an API key on standard input") }
                value = input
            }
            var settings = store.load()
            if [.textModel, .visionModel, .baseURL].contains(key) {
                try CLIModels.rejectKeyEcho([value], settings: settings)
            }
            if key == .effort, settings.llm.provider == "acp", settings.llm.selectedACPAgent?.isAgy == true {
                settings = try ResultBox.wait { [settings, value] in
                    do { return try await discovery.resolve(settings, model: nil, effort: value) }
                    catch { throw CLIError.failure(error.localizedDescription) }
                }
            } else {
                try key.apply(value, to: &settings)
            }
            let candidate = SettingsValidation.sanitized(settings)
            let errors = SettingsValidation.validate(candidate)
            if !errors.isEmpty {
                let text = errors.map { "\($0.field): \($0.message)" }.joined(separator: "\n")
                throw CLIError.failure("\(key.rawValue) is not valid — nothing was saved\n\(text)")
            }
            do {
                try store.save(candidate, clear: key == .apiKey && candidate.llm.apiKey == nil)
            } catch {
                throw CLIError.failure(
                    "could not write \(paths.settingsURL.path): \(describe(error))")
            }
            Output.out("\(key.rawValue) = \(key.display(candidate))")
            Output.out("saved to \(paths.settingsURL.path)")
            return 0
        }

        var rest = argv
        if rest.first == "show" { rest.removeFirst() }
        let parsed = try CLIParser.parse(rest, valueOptions: [], flagOptions: ["json"])
        if parsed.flag("help") {
            Output.out(Help.settings)
            return 0
        }
        if let unknown = parsed.positionals.first {
            throw CLIUsage("unknown settings subcommand \"\(unknown)\" (try `show` or `set`)")
        }

        let settings = store.load()
        let exists = FileManager.default.fileExists(atPath: paths.settingsURL.path)
        if parsed.flag("json") {
            var object: [String: JSONValue] = [:]
            for key in SettingsKey.allCases {
                object[key.rawValue] = key.jsonValue(settings)
            }
            object["settings_path"] = .string(paths.settingsURL.path)
            object["settings_file_exists"] = .bool(exists)
            object["migration_pending"] = .bool(store.migrationPending)
            object["secure_available"] = .bool(store.secureAvailable)
            Output.out(CLIFormat.json(.object(object)))
            return 0
        }
        Output.out("settings file  \(paths.settingsURL.path)")
        Output.out("               \(exists ? "in use" : "not created yet — defaults shown")")
        if store.migrationPending {
            Output.out("Pending key migration: unlock secure storage, then run `settings migrate --yes`.")
        }
        Output.out("")
        Output.out(CLIFormat.pairs(SettingsKey.rows(settings)))
        return 0
    }

    // MARK: doctor

    static func commandDoctor(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(argv, valueOptions: [], flagOptions: ["json"])
        if parsed.flag("help") {
            Output.out(Help.doctor)
            return 0
        }
        let environment = ProcessInfo.processInfo.environment
        let store = SettingsStore(url: paths.settingsURL, environment: environment)
        let settings = store.load()
        let fileManager = FileManager.default

        let settingsFileExists = fileManager.fileExists(atPath: paths.settingsURL.path)
        let configExists = fileManager.fileExists(atPath: paths.configDir.path)
        let dataDirExists = fileManager.fileExists(atPath: paths.dataDir.path)
        let modelsDirExists = fileManager.fileExists(atPath: paths.modelsDir.path)
        var journalBytes: Int? = nil
        if let attributes = try? fileManager.attributesOfItem(atPath: paths.journalURL.path),
            let size = (attributes[.size] as? NSNumber)?.intValue
        {
            journalBytes = size
        }

        // API key state — never the key itself.
        let settingsKey = (settings.llm.apiKey ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines)
        let envKey = settingsKey.isEmpty ? store.resolveAPIKey(settings) ?? "" : ""
        let requiresKey = SettingsValidation.providerRequiresAPIKey(settings.llm.provider)
        let keyState: String
        if !requiresKey {
            keyState = "not required (ACP uses the agent's own sign-in)"
        } else if !settingsKey.isEmpty {
            keyState = "set (secure storage)"
        } else if !envKey.isEmpty {
            keyState = "set (PANGRUPA_API_KEY)"
        } else {
            keyState = "not set — add one in Settings, or run `ask --offline-demo`"
        }

        // The active ACP agent, when the `acp` provider is selected: the table
        // and the `--json` payload report the same four facts.
        let acpAgent =
            settings.llm.provider == SettingsValidation.acpProviderID
            ? settings.llm.selectedACPAgent : nil
        let acpCommand: String? = acpAgent.map { agent in
            let command = agent.command.trimmingCharacters(in: .whitespacesAndNewlines)
            let args = agent.args.isEmpty ? "" : "(hidden)"
            return args.isEmpty ? command : command + " " + args
        }
        let acpModel: String? = acpAgent.map { agent in
            let model = agent.model.trimmingCharacters(in: .whitespacesAndNewlines)
            return model.isEmpty ? "(agent default)" : model
        }
        let dataOverride = (environment["PANGRUPA_DATA_DIR"] ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines)

        let limits = InterpreterLimits()
        let dialect = [
            "dialect .pgs",
            "\(StaticChecker.maxSourceLength) chars max",
            "\(limits.maxSteps) steps",
            "\(limits.maxLoopIterations) loop iterations",
            "depth \(limits.maxCallDepth)",
            "\(CLIFormat.number(settings.execTimeoutSeconds, fraction: 0)) s wall clock",
            "no file or network access",
        ].joined(separator: " · ")

        let platform =
            "\(operatingSystemName) (\(architectureName)) — \(ProcessInfo.processInfo.operatingSystemVersionString)"

        if parsed.flag("json") {
            let object: JSONValue = [
                "version": .string(PangrupaProduct.version),
                "platform": .string(platform),
                "config_dir": .string(paths.configDir.path),
                "settings_path": .string(paths.settingsURL.path),
                "settings_file_exists": .bool(settingsFileExists),
                "data_dir": .string(paths.dataDir.path),
                "data_dir_exists": .bool(dataDirExists),
                "data_dir_override": dataOverride.isEmpty ? .null : .string(dataOverride),
                "models_dir": .string(paths.modelsDir.path),
                "models_dir_exists": .bool(modelsDirExists),
                "journal_path": .string(paths.journalURL.path),
                "journal_bytes": journalBytes.map { .number(Double($0)) } ?? .null,
                "owner_path": .string(paths.ownerURL.path),
                "api_key_set": .bool(!settingsKey.isEmpty || !envKey.isEmpty),
                "api_key_required": .bool(requiresKey),
                "api_key_source": .string(
                    settingsKey.isEmpty ? (envKey.isEmpty ? "none" : "PANGRUPA_API_KEY") : "secure storage"),
                "provider": .string(settings.llm.provider),
                "acp_agent_id": .string(settings.llm.acpAgentId),
                "acp_command": acpCommand.map { .string($0) } ?? .null,
                "acp_model": acpModel.map { .string($0) } ?? .null,
                "base_url": .string(settings.llm.baseURL ?? ""),
                "text_model": .string(settings.llm.effectiveModel(vision: false)),
                "vision_model": .string(settings.llm.effectiveVisionModel),
                "separate_vision_model": .bool(settings.llm.separateVisionModel),
                "exec_timeout_seconds": .number(settings.execTimeoutSeconds),
                "turn_budget_seconds": .number(settings.turnBudgetSeconds),
                "script_dialect": .string(dialect),
            ]
            Output.out(CLIFormat.json(object))
            return 0
        }

        var rows: [(String, String)] = [
            ("version", "\(PangrupaProduct.cliName) \(PangrupaProduct.version)"),
            ("platform", platform),
            ("config dir", paths.configDir.path + (configExists ? "" : " (not created yet)")),
            (
                "settings",
                paths.settingsURL.path
                    + (settingsFileExists ? "" : " (not created yet — defaults in use)")
            ),
            ("data dir", paths.dataDir.path + (dataDirExists ? "" : " (not created yet)")),
            ("models dir", paths.modelsDir.path + (modelsDirExists ? "" : " (not created yet)")),
            (
                "journal",
                paths.journalURL.path
                    + (journalBytes.map { " (\(CLIFormat.bytes($0)))" } ?? " (not created yet)")
            ),
            ("api key", keyState),
            (
                "provider",
                settings.llm.provider
                    + (settings.llm.baseURL.map { $0.isEmpty ? "" : " (\($0))" } ?? "")
            ),
            (
                "models",
                settings.llm.provider == SettingsValidation.acpProviderID
                    ? "not used by ACP — the agent profile names its own model"
                    : settings.llm.separateVisionModel
                        ? "text \(settings.llm.effectiveModel(vision: false)) · vision \(settings.llm.effectiveVisionModel) (separate)"
                        : "text \(settings.llm.effectiveModel(vision: false)) · vision same as text"
            ),
            (
                "timeouts",
                "request \(CLIFormat.number(settings.llm.timeoutSeconds, fraction: 0)) s · turn \(CLIFormat.number(settings.turnBudgetSeconds, fraction: 0)) s · engine \(CLIFormat.number(settings.execTimeoutSeconds, fraction: 0)) s"
            ),
            (
                "repairs",
                "\(settings.llm.repairMaxRounds) rounds per turn · max \(settings.llm.maxTokens) tokens"
            ),
            ("script", dialect),
            (
                "developer env",
                "PANGRUPA_API_KEY: \(envKey.isEmpty ? "not set" : "set") · PANGRUPA_DATA_DIR: \(dataOverride.isEmpty ? "not set" : dataOverride)"
            ),
        ]
        // The `acp` provider runs an agent profile the user configured in the
        // app; `doctor` names it right under the provider it belongs to.
        if settings.llm.provider == SettingsValidation.acpProviderID {
            let agentRows: [(String, String)]
            if let agent = settings.llm.selectedACPAgent {
                agentRows = [
                    ("acp agent", "\(agent.displayName) [\(agent.id)]"),
                    ("acp command", acpCommand ?? ""),
                    ("acp model", acpModel ?? ""),
                ]
            } else {
                agentRows = [("acp agent", "(none — pick one in Settings)")]
            }
            if let index = rows.firstIndex(where: { $0.0 == "provider" }) {
                rows.insert(contentsOf: agentRows, at: index + 1)
            }
        }
        #if os(Windows)
        let owner = (try? WindowsStorage.read(paths.ownerURL, limit: 128)).flatMap { String(data: $0, encoding: .utf8) }
        #else
        let owner = try? String(contentsOf: paths.ownerURL, encoding: .utf8)
        #endif
        if let owner {
            let trimmed = owner.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { rows.append(("owner", trimmed)) }
        }
        Output.out(CLIFormat.pairs(rows, indent: 0))
        return 0
    }

    // MARK: Shared helpers

    /// A user path, with `~` expanded; `fileURLWithPath` resolves relative paths
    /// from the working directory.
    static func fileURL(_ raw: String) -> URL {
        URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL
    }

    /// Write `data` to `url`, creating the parent directory, replacing a file.
    static func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw CLIError.failure("could not write \(url.path): \(describe(error))")
        }
    }

    /// Copy the artifacts of one model into `dir` under their canonical names.
    static func copy(_ files: ArtifactFiles, into dir: URL) throws -> ArtifactFiles {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func place(_ source: URL?, _ name: String) throws -> URL? {
            guard let source, FileManager.default.fileExists(atPath: source.path) else {
                return nil
            }
            let destination = dir.appendingPathComponent(name)
            if source.standardizedFileURL == destination.standardizedFileURL { return destination }
            let data = try Data(contentsOf: source)
            try write(data, to: destination)
            return destination
        }
        return ArtifactFiles(
            stl: try place(files.stl, "model.stl"),
            step: try place(files.step, "model.step"),
            glb: try place(files.glb, "model.glb"),
            threeMF: try place(files.threeMF, "model.3mf"),
            pgs: try place(files.pgs, "model.pgs"))
    }

    /// A reply with its fenced code block(s) removed: the prose the model wrote
    /// around the script, so the terminal shows the code exactly once.
    static func proseOf(_ reply: String) -> String {
        var out: [String] = []
        var insideFence = false
        for line in reply.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("```") {
                insideFence.toggle()
                continue
            }
            if insideFence { continue }
            let text = String(line)
            // Removing the fence can leave two blank lines in a row.
            if text.trimmingCharacters(in: .whitespaces).isEmpty,
                out.last?.trimmingCharacters(in: .whitespaces).isEmpty == true
            {
                continue
            }
            out.append(text)
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One line describing why an engine run failed.
    static func runFailure(_ run: EngineRun) -> String {
        let stage = run.stage == .staticCheck ? "static check" : "run"
        return "\(stage) failed — \(run.error ?? "unknown error")"
    }

    static func describe(_ error: Error) -> String {
        if let script = error as? ScriptError { return script.description }
        if let stl = error as? STLError { return stl.description }
        let localized = error.localizedDescription
        if !localized.isEmpty, localized != "The operation couldn’t be completed." {
            return localized
        }
        return String(describing: error)
    }

    static func eventLine(_ event: TurnEvent) -> String {
        switch event {
        case .turnStarted: return "turn started"
        case .fetchStarted(let count): return "fetching \(count) reference\(count == 1 ? "" : "s")"
        case .fetchDone(let fetched, let pages, let failed):
            return "references: \(fetched) fetched, \(pages) pages, \(failed) failed"
        case .stlStarted(let name): return "analysing \(name)"
        case .stlDone(let ok, let triangles, let components, let reason):
            return "stl: \(ok ? "ok" : "failed") \(triangles.map { "\($0) triangles" } ?? "")"
                + (components.map { ", \($0) bodies" } ?? "") + (reason.map { " — \($0)" } ?? "")
        case .llmStarted(let repair, let round, let noop):
            return "model" + (repair ? " (repair \(round ?? 0))" : noop ? " (recheck)" : "") + " …"
        case .llmDone(let repair, let round, let noop):
            return "model answered" + (repair ? " (repair \(round ?? 0))" : noop ? " (recheck)" : "")
        case .execStarted(let repair, let noop):
            return "engine" + (repair ? " (repair)" : noop ? " (recheck)" : "") + " …"
        case .execDone(let repair, let noop):
            return "engine done" + (repair ? " (repair)" : noop ? " (recheck)" : "")
        case .repairStarted(let round, let rounds): return "repair \(round)/\(rounds)"
        case .modelReady(let info):
            return "model ready: \(info.id), \(info.mesh?.triangles ?? 0) triangles"
        case .turnDone(let result): return "turn done" + (result.ok ? "" : " (failed)")
        case .turnFailed: return "turn failed"
        }
    }

    static func meshValue(_ figures: MeshFigures) -> JSONValue {
        [
            "triangles": .number(Double(figures.triangles)),
            "bbox_mm": .array(figures.bboxMM.map { .number($0) }),
            "volume_mm3": .number(figures.volumeMM3),
        ]
    }

    static func sessionValue(_ session: PartSession) -> JSONValue {
        [
            "id": .string(session.id),
            "title": .string(session.title),
            "created_at": .string(Timestamps.string(from: session.insertedAt)),
            "updated_at": .string(Timestamps.string(from: session.updatedAt)),
        ]
    }

    static func messageValue(_ message: ChatMessage) -> JSONValue {
        [
            "seq": .number(Double(message.seq)),
            "role": .string(message.role.rawValue),
            "content": .string(message.content),
            "code": message.code.map { .string($0) } ?? .null,
            "meta": message.meta,
            "inserted_at": .string(Timestamps.string(from: message.insertedAt)),
        ]
    }

    static func modelValue(_ model: BuiltModel) -> JSONValue {
        [
            "id": .string(model.id),
            "mesh": meshValue(model.mesh),
            "has_glb": .bool(model.hasGLB),
            "script_file": model.scriptFile.map { .string($0) } ?? .null,
            "inserted_at": .string(Timestamps.string(from: model.insertedAt)),
        ]
    }

    /// The mesh profile as JSON: stats, sections and the four base64 renders,
    /// with the same keys `MeshProfile` encodes.
    static func profileValue(_ profile: MeshProfile) -> JSONValue {
        let stats = profile.stats
        var statsObject: [String: JSONValue] = [
            "triangles": .number(Double(stats.triangles)),
            "vertices": .number(Double(stats.vertices)),
            "bbox_min": .array(stats.bboxMin.map { .number($0) }),
            "bbox_max": .array(stats.bboxMax.map { .number($0) }),
            "bbox_size": .array(stats.bboxSize.map { .number($0) }),
            "volume": .number(stats.volume),
            "area": .number(stats.area),
            "watertight": .bool(stats.watertight),
            "components": .number(Double(stats.components)),
        ]
        if let faces = stats.faceTypes {
            statsObject["face_types"] = .object(faces.mapValues { .number(Double($0)) })
        }
        let sections: [JSONValue] = profile.sections.map { section in
            [
                "axis": .string(section.axis),
                "offset": .number(section.offset),
                "loops": .array(
                    section.loops.map { loop in
                        .array(loop.map { point in .array(point.map { .number($0) }) })
                    }),
            ]
        }
        return [
            "stats": .object(statsObject),
            "sections": .array(sections),
            "renders": .array(profile.renders.map { .string($0) }),
        ]
    }
}

// MARK: - Platform names

private var operatingSystemName: String {
    #if os(macOS)
        return "macOS"
    #elseif os(Linux)
        return "Linux"
    #elseif os(Windows)
        return "Windows"
    #else
        return "unknown OS"
    #endif
}

private var architectureName: String {
    #if arch(x86_64)
        return "x86_64"
    #elseif arch(arm64)
        return "arm64"
    #elseif arch(arm)
        return "arm"
    #else
        return "unknown arch"
    #endif
}
