# PangrupaCore — the conversational 3D modeling engine

`Sources/PangrupaCore` provides native chat, model generation, export, and journal
primitives. The diagram below describes its journal-backed turn runner, not the
wire protocol. Local runs CAD in a worker process and can launch ACP agents.
See the [Local API](api-local.md) and [Web storage](web-offline.md) for the
current workspace and persistence contracts.

    user message + photos + STL
              │
              ▼
    TurnRunner.requestTurn        (one in-flight turn per session)
      Images.validateImages       → user photos (≤3, 4 MB each, 8 MB total)
      StlAttach.validateSTL       → uploaded STL (≤ max_stl_mb)
      References.enrich           → URLs in the message → fetched text
      StlAttach.attachSTL         → mesh analysis block + render images
      images = (stl ++ ref ++ photos).prefix(5), else last turn's cached photos
      LLMClient.generate          → reply (provider: openai / openai-responses / anthropic / acp)
      CodeGen.extractCode         → ```pgs block
      ScriptCadEngine.execute     → ScriptEngine.check → ScriptEngine.run → STL/STEP/GLB
      repair loop (≤ repair_max_rounds, inside turn_budget_seconds)
      no-op recheck               → one re-ask when the mesh is unchanged
      JournalStore.recordTurn     → one journal line; title from the first message
      Events → onEvent closure (turnStarted … modelReady … turnDone/turnFailed)

## Modules

| File | Responsibility |
|---|---|
| `JSONValue.swift` | `JSONValue` enum (object/array/string/number/bool/null), literals, subscripts, `encoded(pretty:)`, `decode(from:)`. |
| `Models.swift` | `PartSession`, `ChatMessage`, `ChatRole`, `HistoryEntry`, `MeshFigures`, `BuiltModel`, drafts (`UserDraft`, `AssistantDraft`, `ModelDraft`), `TurnPhoto`, `TurnInfo`, `Timestamps` (ISO-8601 with microseconds), `PangrupaJSON` (snake_case + ISO-8601 coders). |
| `Settings.swift` | `AppSettings` / `LLMSettings`, `ACPAgent` (one Agent Client Protocol profile), `SettingsValidation` (`providers`, `providerRequiresAPIKey`, `sanitized`, `validate`), `AppPaths`, `SettingsStore`, `AtomicFile`. |
| `JournalStore.swift` | Durable store: in-memory index + append-only `journal.jsonl`. |
| `CodeGen.swift` | Code-fence extraction, truncation diagnosis, error summaries, redaction, repair / no-op / truncated prompt builders, `UserContent` assembly. |
| `Prompts.swift` + `Resources/Skills/*.md` | System prompt (base text + the markdown skill files, sorted by name). |
| `LLMClient.swift` | Provider HTTP request/response mapping, `LLMTransport`, `URLSessionLLMTransport`, error classification, empty-content retry, and the `acp` route (no API key, `acpTransport`, `acpScratchDir`). |
| `ACPClient.swift` | Agent Client Protocol over stdio (JSON-RPC 2.0, one object per line): `ACPLaunch`, the `ACPPipe` / `ACPTransport` seams, `ProcessACPTransport`, `ACPClient` (framing, id correlation, notification stream, server-request refusals, per-request timeouts, shutdown, `imagePromptSupported` from `initialize`). |
| `ACPProvider.swift` | One ACP turn: profile → launch, handshake (`capabilityObserver`), optional `session/set_model`, image-capability refusal, `session/prompt`, `stopReason` → finish reason, prompt-block building, error mapping, `handshakeCapabilities(settings:)` and `ACPAgentCapabilities`. |
| `Images.swift` | Uploaded photo validation (`RawPhoto`, `Images`, `InputImage`). |
| `StlAttach.swift` | Uploaded STL validation and analysis (`RawSTL`, `StlAttach`, `STLAttachment`). |
| `References.swift` | URL detection, fetch, HTML-to-text, datasheet notes (`References`, `ReferenceFetcher`). |
| `PDFTextExtractor.swift` | Pure-Swift PDF text extraction (DEFLATE inflater + content-stream text operators). |
| `Events.swift` | `TurnEvent`, `TurnResult`, `TurnMeta`, `TurnArtifacts`, `ModelReadyInfo`. |
| `Engine.swift` | `CadEngine` protocol, `ScriptCadEngine`, `EngineRun` (`modelDir` names the per-run folder, also on failure), `ModelArtifacts`, `EngineStage`. |
| `TurnPipeline.swift` | `TurnRunner` — the turn state machine described above. |
| `Workspace.swift` | Façade for journal-backed native sessions. |

## Journal storage layout

Local and its CLI now share `~/.pangrupa-local/v1` by default. To import older
sessions, stop writers and run `pangrupa serve --import DIRECTORY` on a copy of
the journal directory below. Each import creates new projects.

    <configDir>/settings.json            settings (0600, written atomically)
    <dataDir>/owner.txt                  this installation's owner id (32 hex)
    <dataDir>/journal.jsonl              append-only journal (0600, fsynced per line)
    <dataDir>/models/<ownerID>/<modelID>/model.pgs   and model.stl/.step/.glb

`configDir` is `~/.config/pangrupa` on Linux, `~/Library/Application
Support/Pangrupa` on macOS and `%APPDATA%/Pangrupa` on Windows; `dataDir` is
`<configDir>/data`, overridable with the `PANGRUPA_DATA_DIR` environment
variable. `AppPaths(configDir:dataDir:environment:)` lets tests inject both.

The journal has one JSON object per line, `v/op/…`:

| `op` | Payload |
|---|---|
| `create_session` | `session` |
| `set_title` | `session_id`, `title`, `updated_at` |
| `record_turn` | `session_id`, `updated_at`, `user`, `assistant`, `model` (one line per turn, applied atomically) |
| `msg_add` | `message` (written by compaction) |
| `model_add` | `model` (written by compaction) |

Replay tolerates a torn last line (the partial line is truncated away) and
skips any line it cannot decode. Compaction rewrites the journal from the
in-memory snapshot when the file exceeds 4 MiB or 2000 lines, then reopens the
append handle. `init(dataDir:journal:compactionBytes:compactionLines:)` exists
for tests; `journal: false` is memory-only.

Image bytes are never persisted: turn-level `photos` meta holds only `label`,
`media_type`, `bytes` and the optional 64 KiB `thumb`. Base64 data URLs are
redacted from every error string that leaves the engine.

## Settings

`settings.json` (snake_case), all fields optional on load with these defaults:

| Field | Default | Notes |
|---|---|---|
| `llm.provider` | `"openai"` | `"openai"` (Chat Completions), `"openai-responses"` (Responses API), `"anthropic"` (Messages API) or `"acp"` (any Agent Client Protocol server, run as a child process) |
| `llm.base_url` | `null` | nil/empty → the provider default (`https://api.openai.com/v1`, `https://api.anthropic.com`); unused by `acp` |
| `llm.api_key` | `null` | when blank, `PANGRUPA_API_KEY` from the environment is used; **not used by `acp`** |
| `llm.text_model` | `"gpt-4.1"` | the primary model — every turn uses it unless a separate vision model is enabled |
| `llm.separate_vision_model` | `false` | opt-in switch: use `llm.vision_model` for turns that carry images |
| `llm.vision_model` | `""` | separate vision model, read only while `separate_vision_model` is true; blank follows `text_model` |
| `llm.timeout_seconds` | `600` | per LLM request; for `acp` the `session/prompt` call |
| `llm.max_tokens` | `32768` | doubles once on an empty reply, capped at 65536 |
| `llm.repair_max_rounds` | `3` | automatic fix rounds per turn |
| `llm.acp_agents` | one seeded profile | The ACP agent profiles: `[{id, name, command, args, model}]` (see the ACP provider section) |
| `llm.acp_agent_id` | the seeded profile's id | Which profile `acp` runs; must name a profile in `llm.acp_agents` |
| `use_gpu` | `true` | Auto tries WebGPU and WebGL2 before CPU fallback; `false` selects CPU rendering |
| `turn_budget_seconds` | `900` | no repair round or no-op re-ask starts past it |
| `exec_timeout_seconds` | `60` | script wall clock |
| `max_stl_mb` | `20` | uploaded STL size limit |

**One model by default.** Every turn uses `llm.text_model`; a model for images
is opt-in through `llm.separate_vision_model`. Only while that switch is on is
`llm.vision_model` required — `validate(_:)` reports it as `llm.vision_model`
"vision model is required" when it is blank; while the switch is off it is
neither required nor read, and `sanitized(_:)` clears it to `""`. The effective
model is `LLMSettings.effectiveModel(vision:)`: the primary `text_model`, or
the trimmed `vision_model` when the switch is on and the turn carries images
(a blank vision id still falls back to the primary). That same effective id
drives the `model` field of every HTTP request body, the turn's `meta.model`
(and `LLMClient`'s `buildRequest`), and the `vision_model` value printed by
`settings show` / `doctor`.

**Legacy files.** A stored `vision_model` that differs from `text_model` (and
no `separate_vision_model` key) decodes as `separate_vision_model: true` with
that model kept, so a split config keeps working. A missing or identical
`vision_model` decodes as `separate_vision_model: false` with
`vision_model: ""`, so a later change to `text_model` moves vision turns with
it. An explicit `separate_vision_model` in the file always wins.

`SettingsStore(url:environment:)` loads (missing/corrupt → defaults), saves
atomically with 0600 permissions, and resolves the API key
with the field keys above; `sanitized(_:)` trims strings (including every ACP
profile field) and lowercases the provider; `providerRequiresAPIKey(_:)` is
false for `acp`; an unknown provider is reported by `validate(_:)`, not rewritten.
`Workspace.settings` persists on set
new value to the single `onSettingsChanged` handler; `LLMClient` reads the
current settings on every call, so a model or key change applies to the next
turn without restarting.

## LLM providers

| Provider | Request | Reply |
|---|---|---|
| `openai` | `POST {base}/chat/completions`, `{model, max_tokens, messages: [system] + history + user}`; user content is a string for text-only turns or `[{type:"text",text}, {type:"image_url",image_url:{url}}]` | `choices[0].message.content` (string or text parts), `reasoning_content`/`reasoning`, `finish_reason` |
| `openai-responses` | `POST {base}/responses`, `{model, max_output_tokens, instructions, input: [...]}` with `input_text`/`input_image` user parts | `output[]` → `message.content[].output_text`; reasoning item `summary[].text`; status `incomplete` → finish reason `length` |
| `anthropic` | `POST {base}/v1/messages`, headers `x-api-key`, `anthropic-version: 2023-06-01`; `{model, max_tokens, system, messages}` with `{type:"image",source:{type:"base64",media_type,data}}` | content blocks `text` / `thinking`, `stop_reason` (`max_tokens` is normalised to `length`, as `openai-responses` maps status `incomplete` to `length`) |
| `acp` | spawns the selected agent profile and speaks JSON-RPC 2.0 over its stdio (no HTTP, no API key) — see the next section | streamed `agent_message_chunk` text, `stopReason` mapped to the finish-reason vocabulary (`end_turn` → `stop`, `max_tokens` → `length`) |

Every HTTP request body's `model` is `settings.llm.effectiveModel(vision:)` —
the primary `text_model`, or the separate vision model when
`separate_vision_model` is on and the turn carries images.

Errors: missing key → `no LLM API key configured — open Settings and add one`;
empty reply → `model returned empty content (reasoning consumed the token
budget)` (retried once with `max_tokens` doubled when `2 * max_tokens <= 65536`);
non-200 → `HTTP <status>: <short redacted extract ≤300 chars>`; a timeout (or a
message mentioning timeout / timed out) → `CodeGen.timeoutMessage(timeoutSeconds:)`.
Every error string passes through `CodeGen.redactDataURLs`.

## ACP provider (agent-agnostic)

`acp` runs any **Agent Client Protocol** server as a child process and speaks
JSON-RPC 2.0 to it over stdin/stdout, one JSON object per line, with the child's
stderr drained into a small bounded log tail for diagnostics. Nothing in the
code knows which agent answers: the program, its arguments and an optional model
come from a **profile** in the settings.

**Profile schema** (`llm.acp_agents`, a list; `llm.acp_agent_id` selects one):

| Field | Meaning |
|---|---|
| `id` | Stable identifier used by `llm.acp_agent_id`; unique across the list |
| `name` | Optional display name (the picker, `doctor`, `settings show`); empty → the profile is shown by its `command`, else its `id` |
| `command` | The program to run (a bare name is looked up in `PATH`; a path is used as-is, `~` expanded) |
| `args` | That program's arguments, split on whitespace (no shell, so no quoting or globbing), e.g. `acp --stdio` |
| `model` | Optional model id; empty keeps the server's own default |

A fresh install seeds one profile (`antigravity`, `agy acp --stdio`) so the
provider works out of the box. The seed is **data**: no code path branches on an
agent's name, and a test drives the whole flow through a second, differently
named profile to prove it.

**One turn = one session.** `initialize` → `session/new` (in a scratch `cwd`
under the data directory, `mcpServers: []`) → optional `session/set_model` →
`session/prompt` → shutdown (`session/cancel` when a turn is still open, close
stdin, then terminate). `initialize` advertises `fs.readTextFile`,
`fs.writeTextFile` and `terminal` as `false`.

**Prompt.** ACP has no `system` field and a fresh session has no history, so the
prompt carries what the HTTP providers send otherwise: (1) `Prompts.systemPrompt()`,
(2) the prior turns as one `User:` / `Assistant:` labelled text block when there
is history, (3) this turn's `CodeGen.buildUserContent` parts — the message, per
image its label then `{"type":"image","data":"<base64>","mimeType":"…"}` (the
`data:` URL prefix is stripped), and the current-model line.

**Reply.** Only `agent_message_chunk` text goes into the answer. With a live
summary observer (Local chat), client-facing `agent_thought_chunk` text and the
first `in_progress` entry in each `plan` update appear in `thinkingSummary` until
the answer starts. This preview is not saved in the reply or conversation history.
Without an observer the ACP client returns thought text in `reasoning` as before.
OpenAI Responses previews use only `response.reasoning_summary_text.delta`.

`usage_update` and the prompt result's `usage` give the token counts.
`stopReason` maps to the finish-reason
vocabulary: `end_turn` → `stop`, `max_tokens` → `length` (so the truncation
repair fires), `refusal`, `cancelled` and `max_turn_requests` pass through
unchanged, empty → `nil`. An empty reply is `model returned empty content …`, a
refusal/cancellation with no text says so.

**Tolerant by design** (an agent may be older or newer than this client): any
`protocolVersion` the server answers is accepted and recorded; `session/new`
without a `models` list is fine; `session/set_model` is only called when the
profile names a model *and* the server advertised one, and a `-32601` (method
not found) from it means "this server has no model picker" and is ignored;
unknown `sessionUpdate` kinds are ignored rather than fatal; `authMethods` is
recorded, never required (the agent's own login does that).

**Image capability.** `initialize`'s `agentCapabilities.promptCapabilities.image`
is recorded tri-state in `ACPClient.imagePromptSupported` (parser:
`ACPClient.imagePromptSupported(fromInitializeResult:)`): `true` the agent
accepts prompt images, `false` it says it does not, `nil` it did not say — a
missing `agentCapabilities` / `promptCapabilities` / `image` or a non-boolean
value is *unknown*, never `false`. A turn that carries photos and gets an
explicit `false` fails before `session/new` with
`ACPProvider.imageUnsupportedMessage` (`this ACP agent says it does not accept
images — remove the photos or pick another agent in Settings`): no prompt, no
image bytes and no session reach the agent. Unknown stays compatible — the
prompt goes through unchanged — and a text-only turn always runs. The
advertisement is the agent's, not proof about the model it routes to, so the
Settings screen labels it as the agent's capability.
`ACPProvider.handshakeCapabilities(settings:)` is the handshake-only probe the
Settings `Check vision` action calls on an explicit click: spawn the profile,
`initialize`, read `ACPAgentCapabilities`, shut down — no session, no prompt, no
model call; editing the command draft never runs anything. Every handshake (a
turn or a check) also calls `ACPProvider.capabilityObserver`; `Workspace` wires
it to `VisionCapabilityService.capabilityObserver` over
`<dataDir>/vision_capabilities.json`, so the cached answer stays fresh.

**Permission policy.** The app never grants a tool permission — there is no UI
for it and a turn runs unattended. `session/request_permission` is answered with
ACP's `cancelled` outcome (a protocol-valid refusal that lets the agent carry on
without the tool instead of waiting); any other server→client request
(`fs/read_text_file`, `fs/write_text_file`, `terminal/*`) gets JSON-RPC `-32601`,
which matches the capabilities advertised as `false`.

**Errors.** No API key is involved (`SettingsValidation.providerRequiresAPIKey("acp")`
is false, so the missing-key message never fires for it): the agent carries its
own sign-in. A JSON-RPC error object surfaces the server's own message (e.g. an
unknown model id); `-32000` (authentication required) appends `sign in with the
agent's own CLI`; a command that cannot be found → `ACP command "<name>" not
found — install it or set the ACP command in Settings`; a request that never
answers → `CodeGen.timeoutMessage(timeoutSeconds:)` (handshake steps get 60 s,
the prompt gets `llm.timeout_seconds`); a broken pipe → `the ACP server closed
the connection` with the last stderr line in parentheses. Every string is
redacted through `CodeGen.redactDataURLs`.

**Selecting an ACP agent.** In Local, select **ACP → Agent profile** in Settings.
The browser can select a configured profile, not supply an executable or its
arguments. Edit `llm.acp_agents` in the Local `settings.json` only for trusted
agents. The CLI selects a saved profile with
`pangrupa settings set acpAgent <id>` (`acp_agent_id`), `settings show` lists
the profiles read-only, and `doctor` prints the selected profile.

**The only external dependency is the user's own agent binary**, invoked as a
subprocess; the app ships none and needs none.

## Turn semantics

- One turn per session at a time. The in-flight check and insert are one
  atomic lock section, so racing requests produce exactly one turn and the rest
  fail with `a build is already running for this session — wait for it to finish`.
- Events, in order: `turnStarted(startedMS)` → `fetchStarted/fetchDone` (only
  when the message has URLs) → `stlStarted/stlDone` (only with an STL) →
  `llmStarted/llmDone` → `execStarted/execDone` → (optional) `repairStarted` +
  `llmStarted(repair:true, round:)`/`llmDone` → `execStarted(true)/execDone` →
  `modelReady` → (optional) `llmStarted(noop:true)/llmDone` →
  `execStarted(noop:true)/execDone` → `modelReady` → `turnDone` (or
  `turnFailed` for an unexpected exception). Validation failures emit only
  `turnStarted` and `turnDone`. A cancelled turn emits no further events,
  including no terminal event.
- A reply with no code fence at all is a conversational answer: `ok = true`,
  `codeMissing = true`, no model.
- A reply with a fence but no complete block is a *truncated* reply when the
  provider stopped on its token limit (the normalised token-limit stop reason
  for all four providers: OpenAI `length`, Anthropic `max_tokens`, Responses
  `status: incomplete`, ACP `stopReason: max_tokens`) or when it ends inside an
  unterminated fence; the first repair round then asks for the rest of the
  script (`buildTruncatedRepairMessage`), not for a fix.
- Static-check failures never set `error`/`errorDetail` on the turn until the
  repair loop gives up (only `firstCode`/`firstErr` are carried between rounds);
  runtime failures set `error` (last non-empty line of the message) and
  `errorDetail`.
- When a build succeeds and its mesh is geometrically identical to the previous
  model (every bbox axis within 0.001 mm, volume within max(0.01, 0.1%)) the
  turn asks once more (`buildNoopMessage`) and adopts the new build only if it
  actually changed; a failed re-ask never regresses the first result.
- Persisted per turn: user message meta `{photos, references, stl}`; assistant
  meta `{llm_ms, exec_ms, model, vision, repaired, repair_rounds, noop_retried,
  code_missing, error, error_detail, code_failed}`; a `BuiltModel` row only when
  the turn produced a model. `llmHistory(sessionID:limit:maxChars:)` feeds later
  turns: newest 20 messages, complete code fences replaced with
  `[earlier code elided]` except in the newest assistant message, capped at
  8000 graphemes, with each user message's extracted reference texts
  re-appended after truncation.
- Stop (`TurnRunner.cancelTurn` / `Workspace.cancelTurn`) marks the turn
  cancelled and cancels its task cooperatively (`Task.cancel`): an in-flight
  provider call observes `Task.isCancelled`, while a synchronous script run is
  not interrupted mid-call. No further events are emitted, no repair or no-op
  round starts, and nothing is persisted (no user/assistant message, title,
  model row or journal line; prior messages, models and artifacts are
  preserved). Only artifact folders built by the cancelled turn itself are
  removed (`EngineRun.modelDir`). `requestTurn` returns a failure with
  `TurnRunner.cancelledMessage` (`"the turn was stopped"`), recognised by
  `TurnRunner.isCancelled(_:)`. The session stays busy until the work unwinds,
  then `turnInfo` is `.idle` and a new turn is accepted.

## Public API at a glance

```swift
// Façade (thread-safe)
let paths = AppPaths()                       // or AppPaths(configDir:dataDir:environment:)
let workspace = Workspace(paths: paths)      // optional settingsStore:, transport:
workspace.settings                            // get/set, persists
let session = workspace.newSession()          // sessions are scoped by workspace.ownerID
let result = await workspace.send(
    sessionID: session.id, message: "a rounded 70 x 40 mm name tag",
    photos: [], stl: nil, current: nil,
    onEvent: { event in /* TurnEvent */ })
workspace.cancelTurn(sessionID: session.id)   // cooperative Stop; nothing persisted
workspace.messages(sessionID: session.id)     // [ChatMessage]
workspace.latestModel(sessionID: session.id)  // BuiltModel?
workspace.modelFileURL(modelID: m.id, filename: "model.stl")  // owner-scoped, whitelist only
```

`TurnEvent` is the single stream the UI needs; `TurnResult` is the same
information as a value (`reply`, `code`, `ok`, `error`, `errorDetail`,
`repaired`, `repairRounds`, `codeFailed`, `codeMissing`, `artifacts`, `mesh`,
`meta`). `ModelReadyInfo` gives `id`, `hasGLB`, `scriptFile` and the
`MeshFigures` so the preview can update before the turn ends.

Lower-level pieces used by tests and the CLI: `TurnRunner(store:engine:llm:
settings:references:)`, `ScriptCadEngine(modelsDir:timeoutSeconds:dialect:)`,
`LLMClient(settings:transport:)`, `JournalStore(dataDir:)`, `Prompts.systemPrompt()`,
`CodeGen.*`, `Images.validateImages`, `StlAttach.attachSTL`, `References.enrich`,
`PDFTextExtractor.extract`. Cancellation helpers: `TurnRunner.cancelledMessage`,
`TurnRunner.isCancelled(_:)`.

## Tests
    swift build --target PangrupaCore
    swift test --filter PangrupaCoreTests
    swift build --build-tests        # the whole test bundle must compile too

`swift test --filter` builds every target in the package, so a sibling target
mid-edit blocks it. To run just this suite while that happens:
    ./.build/debug/PangrupaCoreTests-test-runner [PangrupaCoreTests.SuiteName]

By default the tests are offline: a fake `LLMTransport` replays canned provider bodies, a
stub `ReferenceFetcher` serves HTML/handcrafted PDF bytes, an in-memory
`ACPPipe` plays the ACP server, and the STL tests build a 12-triangle cube
through `Primitives.box` + `STLExport`. Suites cover journal
round-trip/replay/torn line/compaction, `llmHistory`, code extraction, image and
STL validation messages, PDF text extraction, the engine (success, static-check
failure, runtime failure), all four LLM providers plus error paths, the ACP
client (framing, id correlation, notification accumulation, a server error
object, a timeout, the permission refusal, shutdown) and the ACP provider
(prompt blocks with images, `stopReason` mapping, profile selection, the
second-profile proof, model-selection skipping, settings round-trip and
validation), the full turn pipeline (success, static repair, runtime repair,
truncation, exhausted rounds, no-op recheck, code-missing, busy guard,
persistence, event order) and the workspace façade. The live ACP test requires
explicit permission and an installed agent. Otherwise it skips itself (`XCTSkip`).

- **PDF datasheets are text-only.** Pages are not rasterised in-process; a
  fetched PDF yields at most 4000 characters of extracted text (simple
  FlateDecode content streams, `Tj`/`TJ`/`'`/`"` operators). Scanned or
  heavily encoded PDFs usually produce nothing and are reported as
  `fetched but no readable pages or text (portal shell or unsupported PDF)`.
  Meta records `pages: 0`.
- **STL renders** come from the mesh profiler (`MeshPromptBlock` + the four
  base64 PNG renders); a render failure never fails the upload.
- **No delete/rename.** `JournalStore` has no session or message delete; the
  journal only grows until compaction rewrites it from memory.
- **Single settings observer.** `Workspace.onSettingsChanged` keeps one handler.
- **`CodeGen.extractCode` falls through empty groups.** A tagged fence that
  turns out empty never hides a later bare fence; fences are paired
  sequentially, so an empty block cannot swallow the next block's opening fence.
- **`buildNoopMessage` adds a `Changes:` ask** to the re-ask text; the reply
  format is otherwise unchanged.
- **Compaction thresholds** are fixed at 4 MiB / 2000 lines in the public
  initializer (injectable through the test initializer).
- **HTML stripping** keeps text only: `<script>`/`<style>` are dropped, block
  tags become single newlines, entities are decoded, runs of spaces collapse.
- **Cancellation is cooperative and inert.** `cancelTurn` marks the turn
  cancelled and cancels its task (`Task.cancel`); an in-flight HTTP/provider
  call observes `Task.isCancelled`, while a synchronous script execution is not
  interrupted mid-call. A cancelled turn emits no further events, starts no
  repair/no-op round, writes no journal line and removes only artifact folders
  it built itself (never a persisted model). It returns the `cancelledMessage`
  failure; the session is idle again after unwind.
- **No fillet/chamfer on solids.** The script language only rounds in 2D
  (`RoundedRectangle`, `Polygon`); the prompt and skills say so explicitly.
- `TurnEvent.fetchDone(fetched:pages:failed:)` reports `failed` as a count (the
  task-level event contract); the per-URL reasons live in the enriched message
  and the `fetch_done` details of the reference layout are not serialised.
- Reference URL fetching caps at 2 URLs and 20 MiB per body; the size message
  reads `pdf larger than 20.0 MB` for any oversized body.
- **One process-wide HTTP session.** `URLSessionLLMTransport` and
  `URLSessionReferenceFetcher` share `SharedHTTPSession.instance`, an ephemeral
  `URLSession` that is never invalidated and never deallocated. A per-request
  session that was invalidated and released aborted the process on Linux
  (swift-corelibs-foundation: `_MultiHandle` deallocated with a non-zero retain
  count) as soon as a request had actually reached an HTTPS server, so the
  session must stay static; per-request timeouts are honoured through
  `URLRequest.timeoutInterval`. When injecting a custom `LLMTransport`, follow
  the same rule: keep the `URLSession` long-lived.
