# Pangrupa

**Describe a part in plain words. Get a 3D model you can print.**

Pangrupa is a cross-platform desktop app for chat-to-CAD. You write what you
need — "a cable clip for a 5 mm cable", "a 40 mm hex pen holder, 90 mm tall" —
a language model answers with a **Pangrupa Modeling Script**, Pangrupa's own
engine builds the solid and verifies it, and you inspect the result in 3D. When
it looks right you download the part as **STL**, **STEP**, **GLB** and the
script itself.

Everything runs on your machine in one pure-Swift process: the script
interpreter, the geometry kernel, the CSG booleans, the STEP/STL/GLB writers,
the CPU renderer and the mesh analyzer. No CAD suite, no subprocess, no external
geometry library. The only network traffic is the model provider you configure,
the ACP agent you point it at, and the reference links you paste.

## How it works

1. **You describe the part** in the chat panel — dimensions, purpose, and
   optionally photos, a PDF or reference links, or an existing STL to
   reverse-engineer.
2. **The model replies** with a short explanation and exactly one fenced
   `pgs` code block: a parametric Pangrupa Modeling Script.
3. **The engine builds it.** The script is statically checked, then executed on
   the in-process interpreter and geometry kernel; the solid is exported to STL,
   STEP and GLB. If the script fails, the error goes back to the model and it
   gets a bounded number of automatic repair rounds.
4. **You inspect the model** in the 3D viewport — orbit, zoom, dimensions,
   volume, triangle count, watertight check — then download STL, STEP, GLB or the
   script, or ask for a change.

## Screenshots

| Chat with a finished turn | The built model and its export panel |
|---|---|
| ![Chat with a finished turn](docs/screenshots/chat.png) | ![The built model and its export panel](docs/screenshots/model.png) |
| **The empty workspace** | **A turn in progress** |
| ![The empty state](docs/screenshots/empty.png) | ![A turn in progress](docs/screenshots/running.png) |
| **Precision guides in the viewer** | **Settings** |
| ![A part with precision guides](docs/screenshots/guides.png) | ![The settings sheet](docs/screenshots/settings.png) |
| **The ACP provider** | **Narrow window** |
| ![Settings with the ACP provider selected](docs/screenshots/acp.png) | ![The narrow layout](docs/screenshots/narrow.png) |
| **Light theme** | **Dark theme** |
| ![The light theme](docs/screenshots/light.png) | ![The dark theme](docs/screenshots/dark.png) |
| **A failed first script, repaired automatically** | **Settings saved** |
| ![A repaired turn](docs/screenshots/repaired.png) | ![The settings sheet right after Save](docs/screenshots/saved.png) |

All twelve are real captures of the built app taken by
`Packaging/visual-check.sh` on Linux; the same script produces the full set
(every state plus the real-interaction frames) into `Packaging/out/visual/`.

## Features

- **Chat to CAD.** Parts, conversation and the built model in one window. Each
  part keeps its whole history, so "make it 10 mm taller" is a one-line message.
- **A real modelling language.** Box, cylinder, cone, sphere, torus, wedge,
  rounded rectangles, slots, polygons and regular polygons; extrude, revolve,
  sweep and thread; union, difference and intersection; translate, rotate,
  scale, mirror, centre. Millimetres, Z up, parametric variables and functions.
- **Built-in verification.** Static check before execution, mesh statistics
  after it: bounding box, volume, area, surface area, body count, watertightness.
- **Mouse navigation (Linux).** Drag with the left or middle button to orbit,
  right-drag or Shift-drag to pan, and scroll to zoom. Fit resets the camera.
  Settings → 3D renderer defaults to GPU (OpenGL 3.3 with up to 4× MSAA).
  Turn it off for CPU rendering. If OpenGL fails to initialise the viewer
  switches to CPU automatically. This setting does not affect exports.
- **Precision guides in the viewer.** `ruler(...)`, `guideBox(...)`,
  `guideLine(...)` and `dimensions()` draw SketchUp-style dimension lines
  (extension lines, 45° ticks, a centred label) over the part so you can check
  the generated size — clay lines with ink labels (espresso in light, sand in
  dark), so the numbers stay legible in both themes. Guides are display-only and
  never exported: STL/STEP/GLB are byte-identical with or without them. The
  viewer dock has a guides toggle.
- **Automatic repair.** A failed build is sent back to the model with the exact
  error and rebuilt — up to the number of rounds you allow, inside a turn budget.
- **STL reverse engineering.** Attach a mesh and Pangrupa analyses it: exact
  cross-section loops, bounding box, volume, four orthographic views — and asks
  the model to rebuild it as clean parametric code.
- **Sending a photo is a chat gesture, not a form.** Click the paperclip and the
  operating system's own file chooser opens, filtered to images and `.stl` and
  multi-select; or paste an image with **Ctrl+V**; or drop a file on the window.
  The composer chip shows the photo itself, and so does the sent bubble. Each
  photo is normalised to a JPEG with a 1280 px long edge before it is sent, so a
  12 MP phone snapshot fits the 4 MB ceiling instead of being turned away.
  Limits: 2 photos and 1 STL per turn, 4 MB per photo, 8 MB across the turn,
  20 MB per STL. The image reaches every provider the same way — `image_url` on
  Chat Completions, `input_image` on the Responses API, a base64 `source` on
  Anthropic, an image block on ACP — and the thumbnail that draws the bubble is
  never sent to the model.
- **Photos and datasheets.** Attach photos or paste links (HTML pages and PDFs
  are read as text) and the model sees them alongside your message.
- **Four formats out.** Binary STL for slicers, STEP for CAD, glTF binary for
  viewers, and `.pgs` for the script that made the part.
- **Four providers, one settings screen.** OpenAI Chat Completions, the OpenAI
  Responses API, the Anthropic Messages API, or **ACP** — any Agent Client
  Protocol server, added as an agent profile (command, args, optional model).
  Pick the provider, set the models; only the API providers need a key.
- **Headless CLI.** The same engine and the same workspace from a terminal:
  build a script, run a chat turn, profile an STL, render a PNG.
- **Local by default.** Your parts, models and settings live in one folder on
  your machine; nothing is uploaded except the conversation you send.

## Install

Pick the artifact for your platform. Every installer is a double-click: no
terminal, no environment file, no separate runtime to install.

| Platform | Artifact | What to do |
|---|---|---|
| Linux | `Pangrupa-<version>-x86_64.AppImage` | Make it executable and double-click it. |
| Linux (Debian, Ubuntu) | `pangrupa_<version>_amd64.deb` | Double-click to install with your software centre, or `sudo apt install ./pangrupa_<version>_amd64.deb`. |
| Linux (any) | `Pangrupa-<version>-linux-x86_64.tar.gz` | Unzip, run `bin/pangrupa`, and `./install-desktop-entry.sh` to add it to the application menu. |
| macOS 14+ | `Pangrupa-<version>.dmg` | Open it, drag Pangrupa to Applications, launch it. |
| Windows 10/11 | `Pangrupa-<version>-windows-x64.zip` | Unzip, double-click `Install Pangrupa.cmd`, start Pangrupa from the Start menu. |

**One optional prerequisite, for ACP only.** The `acp` provider talks to an
external program — the agent's own command-line client — so it needs that
client installed and signed in on your machine. The seeded profile uses the
Antigravity CLI (`agy acp --stdio`); any Agent Client Protocol server works once
it is added as a profile in Settings. Pangrupa ships no agent, no model runtime
and no API key of its own, and none of the installers depend on one.

The Linux desktop app draws its window with GTK 4 (`libgtk-4-1`), which GNOME 42+
and the other modern desktops already have. The Windows app uses the WinUI 3
backend and needs the Microsoft Windows App Runtime. `pangrupa-cli` has no GUI
dependency at all: it links Foundation and the Swift runtime only.

### Build from source

Any Swift 5.10 or newer toolchain builds the package (this tree is developed
with Swift 6.4). On Linux also install the GTK 4 development headers the window
backend compiles against:

```sh
# Debian / Ubuntu
sudo apt install libgtk-4-dev libgl-dev clang

git clone <this repository> pangrupa && cd pangrupa
swift build -c release --product pangrupa        # the desktop app
swift build -c release --product pangrupa-cli    # the headless CLI
.build/release/pangrupa                          # start it
```

Building the installers is one script per platform:

```sh
./Packaging/linux/build-appimage.sh     # AppImage + .deb + .tar.gz into Packaging/out/
./Packaging/macos/build-dmg.sh          # Pangrupa.app + .dmg into Packaging/out/
pwsh -File Packaging/windows/build-zip.ps1   # Pangrupa-<version>-windows-x64.zip
```

See [Packaging/README.md](Packaging/README.md) for what each artifact contains.

## First run: Settings

Out of the box the provider is OpenAI and there is no API key, so nothing can be
sent until you paste one or switch to `acp`. (The ACP agent list already holds
one seeded profile — `agy acp --stdio` — and it only works once that agent's own
CLI is installed and signed in.) Open **Settings** (the gear at the foot of the
parts panel), and:

1. **Provider** — `openai` (Chat Completions), `openai-responses`,
   `anthropic` or `acp`.
2. **API key** — your own key, for the three API providers. It is stored in the
   app's settings file with owner-only permissions and is never printed back.
3. **Models** — one model for everything by default (`textModel`, `gpt-4.1` out
   of the box): it answers every turn, including turns with images. If that
   model cannot see images, switch on a separate vision model
   (`separateVisionModel true`, or `settings set visionModel <id>` with a
   different id): image-carrying turns then run on the vision model and
   text-only turns stay on the primary. Older settings files that named a
   second model keep working — a stored `visionModel` that differs from
   `textModel` is taken as the separate one.
4. **Base URL** — leave it empty for the provider's own endpoint, or point it at
   a gateway you control.
5. Optional limits: request timeout, output tokens, repair rounds, the per-turn
   budget and the engine timeout.

**Does this model see images?** Settings answers that in three states —
supported, not supported, unknown — and only explicit evidence moves it off
unknown. **Check metadata** asks the configured provider what the model accepts
(for `acp`, it reads the agent's handshake; a missing key makes it unknown with
no request at all). **Test with image** goes further: it asks you to confirm
first — one generated image, and your provider may charge for it — and only then
sends that one synthetic image with a fixed question, never your photos or your
prompt. A probe that comes back inconclusive (a network or authorisation error,
or a reply that does not answer the question) stays **unknown**; it is never
recorded as not supported. The answer and where it came from (`from model
metadata`, `from synthetic test`, `from agent handshake`) are kept in the data
directory as `vision_capabilities.json`, keyed by a hash of the endpoint and
never by your key.

**Using ACP (Agent Client Protocol).** The `acp` provider is agent-agnostic: it
speaks ACP over stdio to any program you name, so it needs no API key and no
base URL. Settings keeps a list of *agent profiles* — id, display name, command,
args, optional model — and the seeded profile runs an installed Antigravity CLI
(`agy acp --stdio`). Adding another agent is a name, a command and its
arguments in Settings; switching between saved ones is a click, or
`pangrupa-cli settings set acpAgent <id>`. The agent signs in with its own CLI,
never with a Pangrupa key. An agent that says it does not accept images is
refused with a clear message before the turn starts — a text-only turn always
runs — and one that does not say still receives the photos. The protocol details
are in [docs/core.md](docs/core.md).

Settings are saved as soon as you press Save and take effect on the next turn —
no restart. There is no environment file: the JSON settings file *is* the
configuration, and the app, the Settings screen and `pangrupa-cli settings set`
all edit the same file. Two environment variables exist only as developer
conveniences: `PANGRUPA_API_KEY` (a fallback when no key is set in Settings) and
`PANGRUPA_DATA_DIR` (moves the data directory). Neither is required.

## Command line

`pangrupa-cli` is the same engine without a window. Every command has its own
`--help`; failures exit non-zero and print to stderr.

```console
$ pangrupa-cli run examples/hex-holder.pgs --out build/
hex-holder — 298 triangles
  bbox    50.81 x 44 x 90 mm
  volume  41635.037 mm³
  engine  24 ms
  wrote   4 files in /home/you/pangrupa/build

  stl   /home/you/pangrupa/build/model.stl
  step  /home/you/pangrupa/build/model.step
  glb   /home/you/pangrupa/build/model.glb
  pgs   /home/you/pangrupa/build/model.pgs
```

```console
$ pangrupa-cli ask "a 40 mm hex pen holder, 90 mm tall" --out build/ --offline-demo
session   24ee65a0c625017b539a1c6b482383e7
model     gpt-4.1
repaired  no

A hexagonal pen holder: 40 mm across the flats, 90 mm tall, 3 mm wall and a
4 mm floor.

- Cup: a hex prism 40 mm across the flats, 90 mm tall
- Bore: 34 mm across the flats (17 mm inradius), so the wall is 3 mm all round
- Floor: 4 mm thick, so it holds pens
- Foot: 44 mm across the flats, 5 mm tall, so the holder sits flat
- Collar: a ring 42 mm across the flats, 4 mm tall, 86 mm up from the base

Say "make it 110 mm tall" or "add a 6 mm drain hole in the floor" and I will rebuild it.

script:
  // Hex pen holder — 40 mm across the flats, 90 mm tall, 3 mm wall, 4 mm floor.
  // A hexagonal cup with a wider foot and a ring collar near the top.
  let flats = RegularPolygon(20, 6, majorRadius: false)
  …

triangles  298
bbox       50.81 x 44 x 90 mm
volume     41635.037 mm³
timing     llm 1 ms · engine 9 ms

stl   /home/you/build/model.stl
step  /home/you/build/model.step
glb   /home/you/build/model.glb
pgs   /home/you/build/model.pgs
```

(That run used `--offline-demo`, which answers with the built-in sample part so
the whole pipeline can be tried with no key and no network. Drop the flag and it
is a real turn against your configured provider.)

| Command | What it does |
|---|---|
| `run <script.pgs> [--out DIR] [--name NAME] [--stdin]` | Build one script and write `model.stl`, `model.step`, `model.glb`, `model.pgs` (`--stdin` reads the script from a pipe; `--name` sets the workspace part's title). |
| `ask "<prompt>" [--out DIR] [--session ID \| --new]` | One full chat turn through the workspace with the saved settings. `--offline-demo` runs a built-in sample part with no network and no key. |
| `profile <file.stl> [--json]` | Analyse an STL: stats plus the exact prompt block the model receives. |
| `render <script.pgs\|file.stl> --out preview.png [--ortho DIR]` | Render a preview PNG, optionally with the four orthographic views. |
| `sessions [--json]`, `show <session-id> [--json]` | Inspect the parts in the workspace store. |
| `settings [show]`, `settings set <key> <value>` | Read or change the saved settings (`provider`, `baseURL`, `apiKey`, `textModel`, `visionModel`, `separateVisionModel`, `timeoutSeconds`, `maxTokens`, `repairMaxRounds`, `turnBudgetSeconds`, `execTimeoutSeconds`, `maxSTLMB`, `acpAgentId` — also spelled `acpAgent` or `acp_agent_id`; the snake names Core reports, like `base_url` or `text_model`, work too). Agent profiles are added and edited in the app's Settings screen, never from the terminal: `settings show` lists them read-only and `settings set acpAgents …` refuses with a pointer to the app. |
| `doctor` | Versions, paths, configuration state and the script limits. |

```console
$ pangrupa-cli settings set provider anthropic
provider = anthropic
saved to /home/you/.config/pangrupa/settings.json

$ pangrupa-cli doctor
version        pangrupa-cli 0.1.0
platform       Linux (x86_64) — Ubuntu 24.04 LTS
config dir     /home/you/.config/pangrupa (not created yet)
settings       /home/you/.config/pangrupa/settings.json (not created yet — defaults in use)
data dir       /home/you/.config/pangrupa/data (not created yet)
models dir     /home/you/.config/pangrupa/data/models (not created yet)
journal        /home/you/.config/pangrupa/data/journal.jsonl (not created yet)
api key        not set — add one in Settings, or run `ask --offline-demo`
provider       openai
models         text gpt-4.1 · vision same as text
timeouts       request 600 s · turn 900 s · engine 60 s
repairs        3 rounds per turn · max 32768 tokens
script         dialect .pgs · 20000 chars max · 2000000 steps · 200000 loop iterations · depth 64 · 60 s wall clock · no file or network access
developer env  PANGRUPA_API_KEY: not set · PANGRUPA_DATA_DIR: not set
```

On a profile that has already built a part, `doctor` lists one more line: the
workspace `owner` id that names the model folders under `data/models/`.

With the `acp` provider the key line says so, three rows name the active agent
profile (the id in brackets is what `settings set acpAgentId` takes, and the
`models` row says ACP does not use the HTTP model settings at all):

```console
api key        not required (ACP uses the agent's own sign-in)
provider       acp
acp agent      Antigravity (agy) [antigravity]
acp command    agy acp --stdio
acp model      (agent default)
models         not used by ACP — the agent profile names its own model
```

Every report command also takes `--json` (`run`, `ask`, `profile`, `sessions`,
`show`, `settings`, `doctor`). The `ask --json` document is the one scripts read:
`session_id`, `ok`, `reply`, `code`, `error`/`error_detail`, `repaired`,
`repair_rounds`, `code_missing`, the mesh figures (`triangles`, `bbox_mm`,
`volume_mm3`, `guides`), `model_id` — the model folder's name under
`data/models/<owner>/` — `files` (absolute paths of `stl`, `step`, `glb`, `pgs`;
`glb` is `null` when the model has none), `artifacts`
(`{model_id, stl, step, glb, script}`) and `meta` (`model`, `vision`, `llm_ms`,
`exec_ms`). `show --json` repeats `model_id` and `artifacts` beside `session`,
`messages` and `model`.

`pangrupa-bundle` generates the release assets (`icons`, `desktop`, `plist`)
from the same Swift code; it is a build-time tool, see
[Packaging/README.md](Packaging/README.md).

## The modelling script

A script is a short, readable program in millimetres, Z up. The final solid is
whatever is bound to the variable `part`:

```
// Hex pen holder — 40 mm across the flats, 90 mm tall, 3 mm wall, 4 mm floor.
// A hexagonal cup with a wider foot and a ring collar near the top.
let flats = RegularPolygon(20, 6, majorRadius: false)

// The cup: the outer prism minus a bore that stops 4 mm above the base and
// overshoots the rim by 2 mm, so the boolean has clean, closed faces.
let body = extrude(flats, 90)
let bore = extrude(RegularPolygon(17, 6, majorRadius: false), 88).translated(z: 4)
let cup = body - bore

// The foot (44 mm across the flats) sits on the desk; the collar (42 mm)
// is a ring, not a solid, so the holder stays open at the top.
let foot = extrude(RegularPolygon(22, 6, majorRadius: false), 5)
let collarOuter = extrude(RegularPolygon(21, 6, majorRadius: false), 4).translated(z: 86)
let collarInner = extrude(RegularPolygon(17, 6, majorRadius: false), 6).translated(z: 85)
let collar = collarOuter - collarInner

let part = (cup + foot + collar).baseAtZ()
```

- **Solids:** `Box`, `Cylinder`, `Cone`, `Sphere`, `Torus`, `Wedge`.
- **Profiles:** `Rectangle`, `RoundedRectangle`, `Circle`, `Ellipse`, `Slot`,
  `RegularPolygon`, `Polygon`.
- **Operations:** `extrude`, `revolve`, `sweep`, `thread`; `+ - &` (union,
  difference, intersection).
- **Shape methods:** `.translated`, `.rotated`, `.scaled`, `.mirrored`,
  `.baseAtZ`, `.centered`, plus `.bounds`, `.size` and `.volume` for reading.
- **Language:** `let`/`var`, `if`/`else`, `for … in …`, functions, arrays,
  ranges, and the usual maths functions.

The full contract — every built-in, every optional argument, the exact error
messages and the execution limits — is in
[docs/script-language.md](docs/script-language.md). Complete parts are in
[examples/hex-holder.pgs](examples/hex-holder.pgs) and, for the precision guides,
[examples/pcb-case.pgs](examples/pcb-case.pgs).

## Architecture

One Swift package, six libraries and three executables. Cycles in the
dependency graph are impossible: geometry knows nothing about the rest, the
engine knows nothing about the UI.

| Target | Owns |
|---|---|
| `PangrupaGeometry` | The CAD kernel: vectors, meshes, primitives, sketches, CSG booleans, STL/STEP/GLB writers and importers, the pure-Swift PNG encoder, the CPU triangle rasteriser, the mesh analyzer (stats, cross-sections, orthographic views). |
| `PangrupaScript` | The modelling language: lexer, parser, static checker, interpreter with step/loop/depth/wall-clock limits, built-ins. |
| `PangrupaCore` | The application engine: settings and validation, the durable journal store, the workspace façade, the turn pipeline (attachments, references, STL analysis, LLM call, build, repair loop, no-op recheck, persistence), the LLM client for the four providers (three HTTP APIs and the ACP client), PDF text extraction. |
| `PangrupaDesign` | Design tokens: the four-colour warm palette, light and dark themes, metrics, typography, the brand emblem. |
| `PangrupaUI` | The view layer in SwiftCrossUI (GTK on Linux, WinUI on Windows, AppKit on macOS): shell layout, parts panel, chat, 3D viewport, inspector, settings sheet. No CAD logic. |
| `pangrupa` | The desktop app: one window, one view-model, one shell. |
| `pangrupa-cli` | The headless CLI: `run`, `ask`, `profile`, `render`, `sessions`, `show`, `settings`, `doctor`. |
| `pangrupa-bundle` | The release-asset tool: icon set, `.desktop` entry, `Info.plist`. |

Supporting library: `PangrupaCLIKit` — the pure pieces the CLI and its tests
share: argument parsing, terminal formatting, the settings-key mapping and the
release-asset generators.

The look is one warm four-colour palette used 60:30:10. **Sand `#E4E0E1`** is
the field on every surface — the window, the panels, the 3D backdrop.
**Linen `#D6C0B3`** is reserved for bounded controls (buttons, chips, inputs,
nav rows) and **espresso `#493628`** is the ink and the primary fill; the two
make up the structure band. **Clay `#AB886D`** is the accent only — the active
tool, the selection, meters, focus, badges — never a large area. The 3D solid
is a neutral tone with espresso edges, not clay. Light is the default theme
and dark is a first-class switch. Inter ships inside the app with its licence,
so nothing has to be installed to get the right type.

More depth: [docs/core.md](docs/core.md) (the turn pipeline and storage),
[docs/geometry.md](docs/geometry.md) (the kernel and CSG),
[docs/rendering.md](docs/rendering.md) (rendering and mesh analysis),
[docs/design.md](docs/design.md) (visual design) and
[docs/ux.md](docs/ux.md) (the window, copy and flows).

## Safety and limits

- **The script language has no I/O.** No file access, no network, no clock, no
  random numbers: the same script always produces the same solid. `import`,
  `open`, `eval`, `exec` and `random` are rejected by the static checker.
- **Every execution is bounded.** At most 20 000 characters of source, 2 000 000
  interpreter steps, 200 000 loop iterations, 64 nested calls, 600 nested
  evaluations, and a wall-clock limit enforced by the engine (60 s by default,
  `execTimeoutSeconds`).
- **A turn is bounded too.** Automatic repairs stop after `repairMaxRounds`
  attempts (3 by default) or when the per-turn budget (`turnBudgetSeconds`, 900 s
  by default) runs out.
- **One turn at a time per part.** A second message while a build is running is
  refused with a plain message instead of racing.
- **Stop cancels, and writes nothing.** Pressing **Stop** on a running turn
  cancels the in-flight request: no further repair round starts, the part keeps
  the model it already had, and the session returns to idle.
- **Attachments are validated before they are sent.** Photos and STLs have size,
  type and format limits (`maxSTLMB`, 20 MB by default); an attached STL is
  parsed and analysed locally.
- **Nothing secret is printed.** Errors are redacted of data URLs, and no
  command or screen ever shows your API key.

## Where your data lives

| | Linux | macOS | Windows |
|---|---|---|---|
| Settings | `~/.config/pangrupa/settings.json` | `~/Library/Application Support/Pangrupa/settings.json` | `%APPDATA%\Pangrupa\settings.json` |
| Parts and models | `~/.config/pangrupa/data/` | `~/Library/Application Support/Pangrupa/data/` | `%APPDATA%\Pangrupa\data\` |

Inside the data directory: `journal.jsonl` (the append-only record of your parts
and turns), `owner.txt` (this installation's id),
`models/<owner>/<model>/` with `model.stl`, `model.step`, `model.glb` and
`model.pgs` for every model you have built, and `vision_capabilities.json` (the
cached answer to "does this model take images" — an endpoint and model identity
hashed, never your key). Removing the folder resets Pangrupa; copying it moves
your work to another machine.

## Development

```sh
swift build                  # everything, debug
swift build -c release       # everything, optimised
swift test                   # the whole test suite
swift run pangrupa-cli doctor
swift run pangrupa-cli run examples/hex-holder.pgs --out build/
swift run pangrupa-cli ask "a 40 mm hex pen holder" --offline-demo
swift run pangrupa-cli profile build/model.stl
swift run pangrupa-cli render examples/hex-holder.pgs --out build/preview.png --ortho build/views
```

The desktop app has launch flags for demos and visual checks:

```sh
swift run pangrupa --demo                    # seed the sample part, offline
swift run pangrupa --preview model           # open in one screenshot state
swift run pangrupa --preview chat --reduce-motion
```

`--preview` takes `empty`, `chat`, `model`, `running`, `guides`, `settings`,
`acp`, `narrow`, `error`, `repaired`, `attach`, `photo`, `busy`, `saved`,
`light` or `dark`, and `Packaging/visual-check.sh` captures the set (plus the
real-interaction frames: typing, Send, Copy, the theme toggle, Save and Cancel)
and verifies it.
The flags and nothing else select those modes.

Requirements: the package manifest is `swift-tools-version: 5.10`, so any Swift
5.10 or newer toolchain builds it; it is developed and tested with the Swift 6.4
toolchain on Linux, and macOS 14+ and Windows 10/11 are the other targets. The
Linux desktop app compiles against the GTK 4 development headers.

## License

Pangrupa is released under the [Apache License 2.0](LICENSE). You may use it,
modify it and redistribute it, commercially or otherwise, provided you keep the
licence and the copyright notices. See [LICENSE](LICENSE) for the full text.
