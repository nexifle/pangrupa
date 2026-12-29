// Pangrupa — demo and preview support for visual verification.
//
// Used only when the app is launched with `--demo` or `--preview <state>`.
// Nothing here touches the network: the "model" is a canned provider response,
// and the part it describes is the same sample the offline CLI demo builds, so
// the transcript, the artifacts and the rendered mesh are exactly what a real
// turn would have produced.

import Foundation
import PangrupaCLIKit
import PangrupaCore
import PangrupaDesign
import PangrupaGeometry
import PangrupaUI

// MARK: - Launch flags

public enum PreviewState: String, Sendable {
    case empty
    case chat
    case running
    case model
    case settings
    /// The settings sheet with the ACP provider selected: the agent picker and
    /// the agent's own fields instead of endpoint and key.
    case acp
    case narrow
    case dark
    case light
    /// A part built with precision guides: dimension lines, guide boxes and
    /// the overall dimensions drawn over the solid in the viewer.
    case guides
    /// A failed turn: the error banner, `try again` and an error detail row.
    case error
    /// Attachments waiting in the composer: one photo and one STL.
    case attach
    /// A photo sent and a photo still attached: the sent bubble's thumbnail and
    /// the composer chip's in one frame.
    case photo
    /// Sending while a turn is already running: the refusal notice.
    case busy
    /// The settings sheet just after Save: the acknowledgement in the footer.
    case saved
    /// A turn whose first script failed the static check and whose repair round
    /// succeeded: the repaired note on the assistant card and a real part.
    case repaired
    /// Not a screenshot state: only the demo part is seeded.
    case demo
}

/// What the command line asked for.
public struct LaunchFlags: Equatable, Sendable {
    /// The state the shell should be put in, if any.
    public var preview: PreviewState?
    /// Seed the sample part through the offline provider.
    public var demo: Bool
    /// Turn off pulses, auto-rotate and cross-fades.
    public var reduceMotion: Bool

    public init(preview: PreviewState? = nil, demo: Bool = false, reduceMotion: Bool = false) {
        self.preview = preview
        self.demo = demo
        self.reduceMotion = reduceMotion
    }

    /// `true` when the seeded workspace should be used for this launch.
    public var wantsDemo: Bool { demo || (preview.map { $0 != .empty } ?? false) }

    /// Parses `--demo`, `--reduce-motion` and `--preview <state>` /
    /// `--preview=<state>`. Unknown arguments are ignored.
    public static func parse(_ arguments: [String]) -> LaunchFlags {
        var flags = LaunchFlags()
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--demo" {
                flags.demo = true
            } else if argument == "--reduce-motion" {
                flags.reduceMotion = true
            } else if argument == "--preview" {
                if index + 1 < arguments.count {
                    index += 1
                    flags.preview = PreviewState(rawValue: arguments[index].lowercased()) ?? .chat
                }
            } else if argument.hasPrefix("--preview=") {
                let value = String(argument.dropFirst("--preview=".count)).lowercased()
                flags.preview = PreviewState(rawValue: value) ?? .chat
            }
            index += 1
        }
        return flags
    }
}

// MARK: - The canned provider

/// Answers a turn with the canned reply it asks for, so every turn — the
/// seeded part, the guide showcase, the repair round, the two follow-ups —
/// exercises the whole pipeline (extraction, the engine, the artifacts, the
/// journal) offline.
public struct DemoTransport: LLMTransport {
    public init() {}

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        // The repair round and the guide showcase are keyed on the body: the
        // repair request carries the failing script and the engine's own
        // message, and the guide prompt is the showcase's own words. Every
        // other turn is answered from the last thing the user said, never from
        // the whole body: the body also carries the history and the earlier
        // replies, and the seeded reply itself prints the word "110".
        let bodyText = String(decoding: request.body, as: UTF8.self)
        let reply: String
        if bodyText.contains(RepairDemo.firstFailure) {
            // The repair round: the request carries the failing script and the
            // engine's own message, and the answer is the part that works.
            reply = RepairDemo.goodReply
        } else if bodyText.contains(RepairDemo.prompt) {
            reply = RepairDemo.brokenReply
        } else if bodyText.contains(SamplePart.guidePrompt) {
            reply = SamplePart.guideReply
        } else {
            reply = Self.reply(to: Self.lastUserMessage(in: request.body))
        }
        let payload: JSONValue = [
            "id": "demo",
            "object": "chat.completion",
            "choices": [
                [
                    "index": 0,
                    "finish_reason": "stop",
                    "message": [
                        "role": "assistant",
                        "content": .string(reply),
                    ],
                ]
            ],
            "usage": ["prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0],
        ]
        return HTTPResponse(
            status: 200,
            headers: ["content-type": "application/json"],
            body: payload.encoded()
        )
    }

    /// The reply to a turn that is neither the repair round nor the guide
    /// showcase: a follow-up the assistant invited is answered with the part it
    /// named, and anything else gets the seeded reply.
    static func reply(to prompt: String) -> String {
        let words = prompt.lowercased()
        if words.contains("110") { return FollowUpDemo.tallReply }
        if words.contains("cube") { return FollowUpDemo.cubeReply }
        return SamplePart.reply
    }

    /// The last user message of a request body, as one string.
    ///
    /// Both shapes the app builds carry the turns in an array of `{role,
    /// content}` entries — `messages` for chat completions, `input` for the
    /// responses shape — and a user message's content is either a plain string
    /// or a list of parts whose text parts are the words (an image part has no
    /// text of its own).
    static func lastUserMessage(in body: Data) -> String {
        guard let root = try? JSONValue.decode(from: body) else { return "" }
        let entries = root["messages"]?.arrayValue ?? root["input"]?.arrayValue ?? []
        for entry in entries.reversed() where entry["role"]?.stringValue == "user" {
            return text(of: entry["content"])
        }
        return ""
    }

    /// The words in a message's content, whichever shape the provider uses.
    private static func text(of content: JSONValue?) -> String {
        guard let content else { return "" }
        if let plain = content.stringValue { return plain }
        guard let parts = content.arrayValue else { return "" }
        return parts.compactMap { $0["text"]?.stringValue }.joined(separator: "\n")
    }
}

// MARK: - The demo part

public enum DemoScript {
    /// The prompt that describes the seeded part.
    public static let prompt = SamplePart.prompt
    public static let title = SamplePart.title
    /// Stands in for a real key so the demo turn reaches the canned provider.
    public static let apiKey = "demo-key"
}

// MARK: - The repaired turn

/// The `repaired` state's turn: a prompt, a first answer whose script does not
/// pass the static check, and the engine's own failure — so the pipeline's
/// repair round runs for real and the card's repaired note is the one a real
/// turn draws.
public enum RepairDemo {
    /// The user's request for this turn. Distinct from the sample prompt so the
    /// canned provider can tell the two apart.
    public static let prompt =
        "a 44 mm hexagonal pen holder, 90 mm tall, with a 3 mm wall, a wider foot and a ring collar"

    /// The part's title in the workspace list.
    public static let title = "44 mm hex pen holder"

    /// The marker the repair request carries: the engine's message, which the
    /// provider answers with the script that works.
    public static let firstFailure = "Your Pangrupa modeling script failed."

    /// The first answer. Its script bores the cup with a variable it never
    /// declares, so the engine refuses it — the failure a real model makes.
    public static let brokenReply = """
        A hexagonal pen holder: 44 mm across the flats, 90 mm tall, 3 mm wall and a 4 mm floor.

        - Cup: a hex prism 44 mm across the flats, 90 mm tall
        - Bore: a hexagonal opening 38 mm across the flats, so the wall is 3 mm all round
        - Foot: 48 mm across the flats, 5 mm tall, so the holder sits flat

        ```pgs
        // Hex pen holder — 44 mm across the flats, 90 mm tall, 3 mm wall, 4 mm floor.
        let flats = RegularPolygon(22, 6, majorRadius: false)
        let body = extrude(flats, 90)

        // The cup: the outer prism minus the bore.
        let cup = body - bore

        let foot = extrude(RegularPolygon(24, 6, majorRadius: false), 5)
        let part = (cup + foot).baseAtZ()
        ```
        """

    /// The repair round's answer: the same 44 mm holder, this time with the bore
    /// declared, so the static check passes and the mesh matches the prompt.
    public static let goodReply = """
        A hexagonal pen holder: 44 mm across the flats, 90 mm tall, a 3 mm wall and a 4 mm floor.

        - Cup: a hex prism 44 mm across the flats, 90 mm tall
        - Bore: 38 mm across the flats, stopping 4 mm above the base, so the floor is solid
        - Foot: 48 mm across the flats, 5 mm tall, so the holder sits flat
        - Collar: a 46 mm hex ring around the rim, 4 mm tall

        ```pgs
        // Hex pen holder — 44 mm across the flats, 90 mm tall, 3 mm wall, 4 mm floor.
        // A hexagonal cup with a wider foot and a ring collar near the top.
        let flats = RegularPolygon(22, 6, majorRadius: false)

        // The cup: the outer prism minus a bore that stops 4 mm above the base and
        // overshoots the rim by 2 mm, so the boolean has clean, closed faces.
        let body = extrude(flats, 90)
        let bore = extrude(RegularPolygon(19, 6, majorRadius: false), 88).translated(z: 4)
        let cup = body - bore

        // The foot (48 mm across the flats) sits on the desk; the collar (46 mm)
        // is a ring, not a solid, so the holder stays open at the top.
        let foot = extrude(RegularPolygon(24, 6, majorRadius: false), 5)
        let collarOuter = extrude(RegularPolygon(23, 6, majorRadius: false), 4).translated(z: 86)
        let collarInner = extrude(RegularPolygon(19, 6, majorRadius: false), 6).translated(z: 85)
        let collar = collarOuter - collarInner

        let part = (cup + foot + collar).baseAtZ()
        ```

        Say "make it 110 mm tall" or "add a 6 mm drain hole in the floor" and I will rebuild it.
        """
}

// MARK: - The follow-up turns

/// The two parts a follow-up turn asks for: the seeded holder made taller (the
/// invitation the seeded reply prints) and a cube (the first suggestion chip).
/// Both are real scripts the engine builds, answered the way a model would: a
/// short description, one `pgs` fence, and the next invitation.
public enum FollowUpDemo {
    /// The taller holder: the seeded part 20 mm up, same wall, floor, foot and
    /// collar proportions. Answers "make it 110 mm tall".
    public static let tallReply = """
        A taller hexagonal pen holder: 40 mm across the flats, 110 mm tall, 3 mm wall and a 4 mm floor.

        - Cup: a hex prism 40 mm across the flats, 110 mm tall
        - Bore: 34 mm across the flats (17 mm inradius), 108 mm tall, so the wall is 3 mm all round
        - Floor: 4 mm thick, so it still holds pens
        - Foot: 44 mm across the flats, 5 mm tall, so the holder sits flat
        - Collar: a ring 42 mm across the flats, 4 mm tall, 106 mm up from the base

        ```pgs
        // Hex pen holder — 40 mm across the flats, 110 mm tall, 3 mm wall, 4 mm floor.
        // A hexagonal cup with a wider foot and a ring collar near the top.
        let flats = RegularPolygon(20, 6, majorRadius: false)

        // The cup: the outer prism minus a bore that stops 4 mm above the base and
        // overshoots the rim by 2 mm, so the boolean has clean, closed faces.
        let body = extrude(flats, 110)
        let bore = extrude(RegularPolygon(17, 6, majorRadius: false), 108).translated(z: 4)
        let cup = body - bore

        // The foot (44 mm across the flats) sits on the desk; the collar (42 mm)
        // is a ring, not a solid, so the holder stays open at the top.
        let foot = extrude(RegularPolygon(22, 6, majorRadius: false), 5)
        let collarOuter = extrude(RegularPolygon(21, 6, majorRadius: false), 4).translated(z: 106)
        let collarInner = extrude(RegularPolygon(17, 6, majorRadius: false), 6).translated(z: 105)
        let collar = collarOuter - collarInner

        let part = (cup + foot + collar).baseAtZ()
        ```

        Say "make it 90 mm tall" or "add a 6 mm drain hole in the floor" and I will rebuild it.
        """

    /// The cube: 30 mm on every side, solid, sitting on the desk. Answers the
    /// first suggestion chip ("a 30 mm cube with a 12 mm hole through the middle").
    public static let cubeReply = """
        A 30 mm cube: 30 × 30 × 30 mm, solid, sitting flat on the desk.

        - Body: a box 30 × 30 × 30 mm, centred on the origin and set down on z = 0
        - Openings: none, the part is the solid itself

        ```pgs
        // 30 mm cube — a solid box, 30 mm on every side, sitting on z = 0.
        let part = Box(30, 30, 30).baseAtZ()
        ```

        Say "a 40 mm hexagonal pen holder" for the pen cup, or "make it 110 mm tall" for a taller one.
        """
}

// MARK: - Seeding

public enum DemoSupport {
    /// Seeds one demo part if the workspace has none, through the real turn
    /// pipeline, so the transcript, the artifacts and the mesh are exactly what
    /// a real turn would have produced.
    @discardableResult
    public static func seedDemoPart(in workspace: Workspace) async -> String? {
        if let existing = workspace.sessions().first { return existing.id }
        // The pipeline refuses to call the provider without a key; the demo
        // transport never reaches the network, so any non-empty value works.
        workspace.updateSettings { settings in
            if (settings.llm.apiKey ?? "").isEmpty {
                settings.llm.apiKey = DemoScript.apiKey
            }
        }
        let session = workspace.newSession(title: DemoScript.title)
        _ = await workspace.send(
            sessionID: session.id,
            message: DemoScript.prompt,
            onEvent: { _ in }
        )
        return session.id
    }

    /// Seeds the guide showcase: one turn, the user's own precision request —
    /// the printable PCB case with its board box, cavity box and dimensions —
    /// so the description, the script and the viewer all show the same part.
    @discardableResult
    public static func seedGuidePart(in workspace: Workspace) async -> String? {
        if let existing = workspace.sessions().first { return existing.id }
        workspace.updateSettings { settings in
            if (settings.llm.apiKey ?? "").isEmpty {
                settings.llm.apiKey = DemoScript.apiKey
            }
        }
        let session = workspace.newSession(title: SamplePart.guideTitle)
        _ = await workspace.send(
            sessionID: session.id,
            message: SamplePart.guidePrompt,
            onEvent: { _ in }
        )
        return session.id
    }

    /// Seeds the repaired turn: one prompt whose first script fails the static
    /// check, answered by the repair round with the part that works. The
    /// pipeline marks the turn `repaired`, which is what the card's quiet note
    /// and the stats are drawn from.
    @discardableResult
    public static func seedRepairedPart(in workspace: Workspace) async -> String? {
        if let existing = workspace.sessions().first { return existing.id }
        workspace.updateSettings { settings in
            if (settings.llm.apiKey ?? "").isEmpty {
                settings.llm.apiKey = DemoScript.apiKey
            }
        }
        let session = workspace.newSession(title: RepairDemo.title)
        _ = await workspace.send(
            sessionID: session.id,
            message: RepairDemo.prompt,
            onEvent: { _ in }
        )
        return session.id
    }

    /// Seeds (when the state wants a part) and then puts the model into the
    /// state the harness asked for.
    @MainActor
    public static func prepare(state: PreviewState?, model: AppModel, workspace: Workspace) async {
        guard let state else { return }
        if state != .empty {
            let id: String?
            switch state {
            case .guides:
                id = await seedGuidePart(in: workspace)
            case .repaired:
                id = await seedRepairedPart(in: workspace)
            default:
                id = await seedDemoPart(in: workspace)
            }
            model.reloadSettings()
            model.reloadSessions(selecting: id)
            model.loadCurrentSession()
        }
        apply(state, to: model)
        markReady(state, in: workspace)
    }

    /// Leaves a marker once the shell is in the requested state, so the
    /// screenshot harness knows when to capture instead of guessing.
    private static func markReady(_ state: PreviewState?, in workspace: Workspace) {
        let directory = workspace.paths.dataDir
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(".preview-ready")
        try? Data((state?.rawValue ?? "none").utf8).write(to: url)
    }

    /// Applies one screenshot state to a model that has just been created.
    @MainActor
    public static func apply(_ state: PreviewState?, to model: AppModel) {
        guard let state else { return }
        switch state {
        case .empty, .demo:
            break
        case .chat, .narrow, .light, .guides, .repaired:
            // Light is the default theme; these states keep it.
            model.isDark = false
            model.settingsDraft.isDark = false
            model.renderPreviewNow(crisp: true)
        case .dark:
            model.isDark = true
            model.settingsDraft.isDark = true
            model.renderPreviewNow(crisp: true)
        case .model:
            // The studio focus: light theme, the export menu open over the viewport.
            model.isDark = false
            model.settingsDraft.isDark = false
            model.exportOpen = true
            model.openDisclosures.insert("sec-dimensions")
            model.renderPreviewNow(crisp: true)
        case .settings:
            model.openOverlay(.settings)
        case .acp:
            // `openOverlay(.settings)` reloads the draft from the saved settings,
            // so the switch to the ACP provider has to come after it.
            model.openOverlay(.settings)
            model.updateSettingsDraft { draft in
                draft.provider = UIText.providerACPValue
                draft.selectAgent(draft.acpAgents.first?.id ?? "")
            }
        case .running:
            model.beginRunningPreview(
                stage: UIText.stageBuilding, startedMS: AppModel.nowMilliseconds() - 4200)
        case .error:
            seedFailedTurn(model)
        case .attach:
            model.attachments = demoAttachments()
        case .photo:
            // The same synthetic photo in both places a thumbnail is drawn: as a
            // chip still waiting in the tray, and as a turn already sent. The
            // transcript is emptied first so the photo turn is the one the frame
            // shows instead of sitting below the seeded part's long answer.
            model.messages = []
            let attachments = demoAttachments()
            model.attachments = attachments
            seedPhotoTurn(model, thumb: attachments.first?.thumbURL)
        case .busy:
            model.beginRunningPreview(
                stage: UIText.stageThinking, startedMS: AppModel.nowMilliseconds() - 11_000)
            model.notice = UIText.busyBanner
        case .saved:
            model.openOverlay(.settings)
            model.settingsSaved = true
        }
        // The preview harness flips `model.isDark` directly instead of going
        // through `toggleTheme`, so hand the toolkit's fields the theme here.
        FieldSkin.apply(isDark: model.isDark)
    }

    // MARK: Attach previews

    /// One photo chip with a real thumbnail and one STL chip, as the composer
    /// draws them. The photo goes through the composer's own intake, so what the
    /// capture shows is what a picked file produces: a 32 pt tile of the image
    /// itself, not a placeholder.
    @MainActor
    private static func demoAttachments() -> [Attachment] {
        var attachments: [Attachment] = []
        if case .success(let prepared) = ImageAttach.prepare(
            data: demoPhotoPNG(), name: "bracket-photo.png")
        {
            attachments.append(
                Attachment(
                    id: "demo-photo", kind: .photo, name: prepared.name,
                    bytes: prepared.bytes, dataURL: prepared.dataURL,
                    thumbURL: prepared.thumbDataURL))
        }
        attachments.append(
            Attachment(id: "demo-stl", kind: .stl, name: "scan.stl", bytes: 2_411_724))
        return attachments
    }

    /// A synthetic photo for the previews: a warm gradient with a machined
    /// cylinder in it, big enough that the thumbnail has to be shrunk. An
    /// out-of-tree render (Pillow) would be a fixture on disk; this is the same
    /// picture, generated.
    private static func demoPhotoPNG(width: Int = 320, height: Int = 240) -> Data {
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for y in 0..<height {
            for x in 0..<width {
                let fx = Double(x) / Double(width)
                let fy = Double(y) / Double(height)
                // A dim bench behind, brighter toward the top, and a steel column
                // standing in the middle of the frame.
                var r = 62 + 46 * (1 - fy) + 18 * fx
                var g = 58 + 40 * (1 - fy) + 14 * fx
                var b = 66 + 34 * (1 - fy) + 10 * fx
                let dx = fx - 0.5
                let dy = fy - 0.58
                let radius = (dx * dx + dy * dy).squareRoot()
                if radius < 0.26 {
                    let shade = 1 - radius / 0.26
                    r += 150 * shade
                    g += 146 * shade
                    b += 138 * shade
                } else if radius < 0.3 {
                    // the part's outline, so the tile reads as an object at 32 pt
                    r *= 0.55
                    g *= 0.55
                    b *= 0.55
                }
                let offset = (y * width + x) * 3
                rgb[offset] = UInt8(max(0, min(255, r)))
                rgb[offset + 1] = UInt8(max(0, min(255, g)))
                rgb[offset + 2] = UInt8(max(0, min(255, b)))
            }
        }
        return PNG.encodeRGB(width: width, height: height, rgb: rgb)
    }

    /// A sent turn that carried a photo: the user's bubble with its thumbnail and
    /// the count beside it, then a short reply. The transcript's own row for a
    /// photo turn, seeded the way the pipeline would have stored it.
    @MainActor
    private static func seedPhotoTurn(_ model: AppModel, thumb: String?) {
        let sessionID = model.currentSessionID ?? ""
        let asked = "make a bracket like this one, 60 mm wide"
        var photo: [String: JSONValue] = [
            "label": .string("reference"),
            "media_type": .string("image/jpeg"),
            "bytes": .number(62_400),
        ]
        if let thumb { photo["thumb"] = .string(thumb) }
        let stamp = Date()
        let next = (model.messages.map(\.seq).max() ?? 0) + 1
        model.messages.append(
            ChatMessage(
                id: "demo-photo-user", sessionID: sessionID, role: .user, content: asked,
                meta: .object(["photos": .array([.object(photo)])]), seq: next,
                insertedAt: stamp))
        model.messages.append(
            ChatMessage(
                id: "demo-photo-assistant", sessionID: sessionID, role: .assistant,
                content: "The bracket is a 60 × 40 mm plate with two 6 mm mounting holes. "
                    + "I kept the proportions from your photo.",
                meta: .object(["repaired": .bool(false)]), seq: next + 1,
                insertedAt: stamp.addingTimeInterval(1)))
    }

    /// A failed turn as the pipeline would have left it: the user's message, the
    /// assistant's reply with `code_missing` and an `error_detail`, and the
    /// banner that offers a retry.
    @MainActor
    private static func seedFailedTurn(_ model: AppModel) {
        let sessionID = model.currentSessionID ?? ""
        let asked = "a 40 mm hexagonal pen holder with a lid that screws on"
        let replied = "A screw lid needs a thread profile the engine does not have, "
            + "so nothing was built. Ask for a push-fit lid instead and I will write the script."
        let detail = "TypeError: shape.thread is not a function\n"
            + "  at build (model.pgs:14:9)\n  at run (engine.pgs:212:5)"
        // A failed build always carries the script it tried, so the frame keeps
        // the ink card the transcript would have had.
        let failed = [
            "// Lid for the 40 mm pen holder — a ring with a thread profile.",
            "let flats = RegularPolygon(21, 6, majorRadius: false)",
            "let rim = extrude(flats, 6).translated(z: 90)",
            "let lid = rim.thread(pitch: 2, depth: 1.2)",
            "let part = lid",
        ].joined(separator: "\n")
        let stamp = Date()
        let next = (model.messages.map(\.seq).max() ?? 0) + 1
        model.messages.append(
            ChatMessage(
                id: "demo-failed-user", sessionID: sessionID, role: .user, content: asked,
                meta: .object([:]), seq: next, insertedAt: stamp))
        model.messages.append(
            ChatMessage(
                id: "demo-failed-assistant", sessionID: sessionID, role: .assistant,
                content: replied, code: failed,
                meta: .object([
                    "code_missing": .bool(false),
                    "error": .string("The script did not build."),
                    "error_detail": .string(detail),
                    "repaired": .bool(false),
                ]),
                seq: next + 1, insertedAt: stamp.addingTimeInterval(1)))
        model.banner = ChatBanner(
            message: "The script did not build.", detail: detail, retry: true)
    }

    /// The data directory used by the verification harness
    /// (`PANGRUPA_DATA_DIR`, the one environment convenience the harness needs).
    public static func paths(environment: [String: String] = ProcessInfo.processInfo.environment) -> AppPaths {
        AppPaths(environment: environment)
    }
}
