# Pangrupa

English | [Bahasa Indonesia](README.id.md)

**Conversational parametric 3D modeling on your desktop.**

Pangrupa is a cross-platform desktop application and CLI for conversational parametric 3D modeling. You describe what you need (for example, "a Canon EF to Fujifilm X lens mount adapter" or "a 350 mm Scandinavian nightstand"), a language model responds with a parametric **Pangrupa Modeling Script (`.pgs`)**, and Pangrupa builds and verifies the solid in-process using its Swift geometry layer and a vendored **Manifold v3.5.5** CSG kernel (C++17). After inspecting the model in an interactive 3D viewport, you can export **STL**, **3MF**, **STEP**, **GLB**, and the `.pgs` script itself.

Everything executes locally with no external CAD suite and no worker subprocess. Network requests are only sent to the LLM provider you configure, the ACP agent you point it at, or reference links you paste into a prompt.

## How it works

1. **Describe the part.** Write dimensions and purpose in the chat panel, and optionally attach photos, an existing STL to reverse-engineer, or HTML/PDF reference links.
2. **Generate a parametric script.** The configured model answers with a brief explanation and one fenced `pgs` code block.
3. **Build and verify in-process.** The script passes a static checker, executes inside the bounded interpreter and Manifold-backed geometry kernel, and exports STL, 3MF, STEP, and GLB. If execution fails, the exact error is returned to the model for a bounded number of automatic repair rounds.
4. **Inspect and export.** Orbit, pan, and zoom the solid in the 3D viewport, review dimensions, volume, triangle count, watertightness, and printability checks, then export the files you need or ask for revisions.

## Screenshots

| Chat with a finished turn | Built model and export panel |
|---|---|
| ![Chat with a finished turn](docs/screenshots/chat.png) | ![Built model and export panel](docs/screenshots/model.png) |
| **Empty workspace** | **Turn in progress** |
| ![Empty workspace](docs/screenshots/empty.png) | ![Turn in progress](docs/screenshots/running.png) |
| **Precision guides in the viewport** | **Settings** |
| ![Precision guides in the viewport](docs/screenshots/guides.png) | ![Settings sheet](docs/screenshots/settings.png) |
| **ACP provider** | **Narrow window** |
| ![Settings with the ACP provider selected](docs/screenshots/acp.png) | ![Narrow layout](docs/screenshots/narrow.png) |
| **Light theme** | **Dark theme** |
| ![Light theme](docs/screenshots/light.png) | ![Dark theme](docs/screenshots/dark.png) |
| **Automatic repair after a failed script** | **Settings saved** |
| ![Repaired turn](docs/screenshots/repaired.png) | ![Settings sheet after saving](docs/screenshots/saved.png) |

All twelve screenshots are real captures of the built desktop app produced by `Packaging/visual-check.sh` on Linux. The same script outputs the full state and interaction capture set into `Packaging/out/visual/`.

## Features

- **Conversational CAD workspace.** Multi-turn history is kept per part, so follow-ups like "make it 10 mm taller" work in a single message. Long messages wrap cleanly and the composer grows automatically across multiple lines.
- **Parametric modeling script (`.pgs`).**
  - Solids: `Box`, `ChamferedBox`, `RoundedBox`, `Cylinder`, `Cone`, `Sphere`, `Torus`, `Wedge`.
  - 2D profiles: `Rectangle`, `RoundedRectangle`, `Circle`, `Ellipse`, `Slot`, `RegularPolygon`, `Polygon`, with sketch `.filleted(...)` and `.chamfered(...)` operations.
  - Modeling operations: `extrude`, `revolve`, `sweep`, `thread`, and boolean `+`, `-`, `&` powered by in-process Manifold v3.5.5.
  - Transforms and queries: `.translated`, `.rotated`, `.scaled`, `.mirrored`, `.baseAtZ`, `.centered`, `.bounds`, `.size`, `.volume`.
  - Millimetres, Z up, parametric variables, loops, conditionals, and functions.
- **3D-print toolkit and verification.** Static script validation before execution, post-build mesh metrics (bounding box, volume, surface area, triangle count, body count, watertightness), printability checks in the inspector, and native **3MF** export alongside **STL**, **STEP**, **GLB**, and **`.pgs`**.
- **Hardware-accelerated 3D viewport.** Uses OpenGL 3.3 / OpenGL ES 3.0 (Wayland) with up to 4x MSAA and automatic fallback to the built-in CPU rasterizer if OpenGL fails to initialize. Supports smooth VSync camera controls (left-drag or middle-drag to orbit, right-drag or Shift-drag to pan, scroll to zoom, Fit to reset).
- **View styles and projections.** Switch face styles (Shaded, Monochrome, Hidden Line, Wireframe), edge modes (X-Ray, Back Edges), and camera projections (Perspective, Parallel, Two-Point Perspective).
- **Precision ruler guides.** `ruler(...)`, `guideBox(...)`, `guideLine(...)`, and `dimensions()` draw SketchUp-style dimension guides continuously on the GPU with upright labels and leader lines. Guides are display-only and never written to exported STL, 3MF, STEP, or GLB files.
- **Automatic repair.** Build failures send the exact error back to the model and re-run within your configured repair rounds and turn budget.
- **STL reverse engineering.** Attach an existing STL (up to 20 MB) for local analysis: exact cross-section loops, bounding box, volume, and four orthographic views handed to the model so it can rebuild the part parametrically.
- **Multimodal context.** Attach photos via the file picker, `Ctrl+V`, or drag-and-drop (normalized to a 1280 px long-edge JPEG, up to 2 photos per turn, 4 MB per photo, 8 MB total per turn). Paste HTML or PDF datasheet links and their text is extracted locally and included in the prompt.
- **Four LLM providers.** OpenAI Chat Completions (`openai`), OpenAI Responses API (`openai-responses`), Anthropic Messages API (`anthropic`), and Agent Client Protocol (`acp`) over stdio with saved agent profiles (seeded with `agy acp --stdio`), plus vision capability probing cached in `vision_capabilities.json`.
- **Headless CLI (`pangrupa-cli`).** Run the same engine and workspace store from a terminal or script without any GUI dependency.
- **Local-first storage.** Parts, transcripts, exported models, and settings live in a single directory on your machine.

## Installation

Choose the package for your platform. Every installer works without a separate runtime or environment file.

| Platform | Artifact | Instructions |
|---|---|---|
| Linux | `Pangrupa-<version>-x86_64.AppImage` | Mark executable and launch directly. |
| Linux (Debian, Ubuntu) | `pangrupa_<version>_amd64.deb` | Install via your software center or `sudo apt install ./pangrupa_<version>_amd64.deb`. |
| Linux (any) | `Pangrupa-<version>-linux-x86_64.tar.gz` | Extract, run `bin/pangrupa`, and optionally run `./install-desktop-entry.sh`. |
| macOS 14+ | `Pangrupa-<version>.dmg` | Open, drag Pangrupa to Applications, and launch. |
| Windows 10/11 | `Pangrupa-<version>-windows-x64.zip` | Extract, run `Install Pangrupa.cmd`, and launch from the Start menu. |

**Optional prerequisite (ACP only).** The `acp` provider communicates over stdio with an external Agent Client Protocol CLI installed and signed in on your machine (the default seeded profile uses `agy acp --stdio`). Pangrupa does not bundle an agent, model runtime, or API key.

**Platform runtime notes.** The Linux desktop app renders with GTK 4 (`libgtk-4-1`), preinstalled on GNOME 42+ and most modern desktops. The Windows build uses WinUI 3 and requires the Microsoft Windows App Runtime. `pangrupa-cli` has no GUI dependency.

### Build from source

Building requires Swift 5.10 or newer (developed with Swift 6.4) and a C++17 compiler (`clang`) for the vendored Manifold kernel. On Linux, also install the GTK 4 and OpenGL development headers:

```sh
# Debian / Ubuntu
sudo apt install libgtk-4-dev libgl-dev clang

git clone <repository-url> pangrupa && cd pangrupa
swift build -c release --product pangrupa        # desktop app
swift build -c release --product pangrupa-cli    # headless CLI
.build/release/pangrupa
```

To build platform installers:

```sh
./Packaging/linux/build-appimage.sh          # AppImage + .deb + .tar.gz in Packaging/out/
./Packaging/macos/build-dmg.sh               # Pangrupa.app + .dmg in Packaging/out/
pwsh -File Packaging/windows/build-zip.ps1   # Pangrupa-<version>-windows-x64.zip
```

See [Packaging/README.md](Packaging/README.md) for artifact contents and details.

## First run and settings

By default, the provider is `openai` with no API key configured. Open **Settings** (gear icon at the bottom of the parts panel) to configure:

1. **Provider:** `openai`, `openai-responses`, `anthropic`, or `acp`.
2. **API key:** Required for the three HTTP API providers. Stored in the local JSON settings file with owner-only permissions and never printed back.
3. **Models:** One model (`textModel`, defaulting to `gpt-4.1`) handles every turn, including images. If your primary model does not accept images, enable a separate vision model (`separateVisionModel` / `visionModel`).
4. **Base URL:** Leave empty for the provider default, or point it at a compatible gateway you control.
5. **Limits and renderer:** Configure request timeout, output token limit, automatic repair rounds, per-turn budget, engine timeout, and toggle GPU vs CPU 3D rendering (Linux).

**Vision capability checks.** Settings tracks whether a model accepts images as supported, not supported, or unknown, backed by explicit evidence saved in `vision_capabilities.json` (keyed by a hash of the endpoint, never your key). **Check metadata** queries provider metadata or the ACP handshake. **Test with image** asks for confirmation first, then sends one synthetic test image with a fixed prompt instead of your own files.

**Using ACP.** The `acp` provider speaks Agent Client Protocol over stdio to any configured agent profile (id, display name, command, arguments, and optional model) and requires no API key or base URL. The seeded profile runs `agy acp --stdio`; you can add additional profiles in Settings and switch with `pangrupa-cli settings set acpAgent <id>`.

Changes take effect on the next turn without restarting. Two optional environment variables exist solely for developer convenience: `PANGRUPA_API_KEY` (fallback when no key is set in Settings) and `PANGRUPA_DATA_DIR` (overrides the data directory).

## Command line

`pangrupa-cli` exposes the same engine and workspace store without a window. Every subcommand supports `--help`; report commands also support `--json`.

```console
$ pangrupa-cli run examples/scandi-nightstand.pgs --out build/
scandi-nightstand — 724 triangles
  bbox    350 x 300 x 550 mm
  volume  10157223.631 mm³
  engine  76 ms
  wrote   5 files in /path/to/pangrupa/build

  stl   /path/to/pangrupa/build/model.stl
  step  /path/to/pangrupa/build/model.step
  glb   /path/to/pangrupa/build/model.glb
  3mf   /path/to/pangrupa/build/model.3mf
  pgs   /path/to/pangrupa/build/model.pgs
```

Run a full chat turn locally with no API key or network using `--offline-demo`:

```console
$ pangrupa-cli ask "a minimalist Scandinavian nightstand, 350 x 300 x 550 mm" --out build/ --offline-demo
```

Drop `--offline-demo` to send the prompt to your configured provider.

| Command | Description |
|---|---|
| `run <script.pgs> [--out DIR] [--name NAME] [--stdin]` | Build a script and write `model.stl`, `model.step`, `model.glb`, `model.3mf`, and `model.pgs`. |
| `ask "<prompt>" [--out DIR] [--session ID \| --new]` | Run a complete chat turn through the workspace. Supports `--offline-demo` and `--json`. |
| `profile <file.stl> [--json]` | Analyze an STL and output mesh statistics plus the prompt block sent to the model. |
| `render <script.pgs\|file.stl> --out preview.png [--ortho DIR]` | Render a preview PNG and optionally four orthographic views. |
| `sessions [--json]`, `show <session-id> [--json]` | Inspect parts stored in the workspace. |
| `settings [show]`, `settings set <key> <value>` | Read or update saved settings (`provider`, `baseURL`, `apiKey`, `textModel`, `visionModel`, `separateVisionModel`, `timeoutSeconds`, `maxTokens`, `repairMaxRounds`, `turnBudgetSeconds`, `execTimeoutSeconds`, `maxSTLMB`, `acpAgentId`). Agent profiles are edited in the desktop app. |
| `doctor` | Show versions, paths, configuration state, and script execution limits. |

`pangrupa-bundle` is a build-time tool that generates release icons, `.desktop` entries, and `Info.plist` files; see [Packaging/README.md](Packaging/README.md).

## Modeling script

A `.pgs` script is written in millimetres with Z up. The final solid is bound to the variable `part`:

```pgs
// Minimalist Scandinavian nightstand — 350 x 300 x 550 mm, open 3-tier shelves and angled tapered legs.
let width = 350
let depth = 300
let height = 550
let thickness = 18
let legHeight = 100
let bodyHeight = height - legHeight
let shelfWidth = width - 2 * thickness
let shelfInset = 2

let panel = Box(thickness, depth, bodyHeight)
let panelX = (width - thickness) / 2
let panelZ = legHeight + bodyHeight / 2
let leftPanel = panel.translated(x: -panelX, z: panelZ)
let rightPanel = panel.translated(x: panelX, z: panelZ)

let shelf = Box(shelfWidth + 2, depth - shelfInset * 2, thickness)
let bottomShelf = shelf.translated(z: legHeight + thickness / 2 + 1)
let midShelf = shelf.translated(z: legHeight + bodyHeight / 2)
let topShelf = shelf.translated(z: height - thickness / 2 - 1)
let body = leftPanel + bottomShelf + rightPanel + midShelf + topShelf

let tilt = 9
let baseLeg = Cone(bottomRadius: 10, topRadius: 19, height: 114, segments: 40)
let angledLeg = baseLeg.rotated(y: -tilt)
    .rotated(x: tilt)
    .translated(x: width / 2 - 40, y: depth / 2 - 40, z: 51)
let floorClip = Box(width + 40, depth + 40, 130).translated(z: 65)
let leg1 = angledLeg & floorClip
let leg2 = leg1.mirrored(axis: "x")
let leg3 = leg1.mirrored(axis: "y")
let leg4 = leg2.mirrored(axis: "y")

let part = (body + leg1 + leg2 + leg3 + leg4).baseAtZ()
```

Full language specifications, built-ins, optional arguments, error messages, and execution limits are documented in [docs/script-language.md](docs/script-language.md). Complete examples are available in [examples/scandi-nightstand.pgs](examples/scandi-nightstand.pgs), [examples/lens-adapter.pgs](examples/lens-adapter.pgs), [examples/name-tag.pgs](examples/name-tag.pgs), and [examples/study-desk.pgs](examples/study-desk.pgs).

## Architecture

Pangrupa is organized as a single Swift package with an acyclic dependency graph: geometry has no UI or LLM dependencies, and the engine has no UI dependencies.

| Target | Responsibility |
|---|---|
| `CManifold` | Vendored Manifold v3.5.5 C++17 CSG kernel and C bridge compiled in-process. |
| `COpenGL` | System module map linking OpenGL on Linux (`pkg-config gl`). |
| `PangrupaGeometry` | CAD kernel: vectors, meshes, primitives (including `ChamferedBox` and `RoundedBox`), 2D sketches with fillet/chamfer, Manifold-backed CSG booleans, STL/3MF/STEP/GLB exporters, pure-Swift PNG encoder, CPU rasterizer, and mesh analyzer. |
| `PangrupaScript` | Modeling language: lexer, parser, static checker, bounded interpreter, and built-ins. |
| `PangrupaCore` | Application engine: settings and validation, append-only journal store, workspace facade, turn pipeline, repair loop, PDF text extraction, vision capability cache, and LLM/ACP clients. |
| `PangrupaDesign` | Design tokens, light/dark themes, typography (bundled Inter), metrics, and brand emblem. |
| `PangrupaUI` | SwiftCrossUI view layer (GTK 4 on Linux, WinUI 3 on Windows, AppKit on macOS), OpenGL 3.3 / OpenGL ES 3.0 viewport, GPU ruler guides, chat, inspector, and settings sheet. |
| `PangrupaCLIKit` | Shared pure-Swift helpers for CLI parsing, formatting, settings-key mapping, and release-asset generation. |
| `pangrupa` | Desktop application executable. |
| `pangrupa-cli` | Headless command-line executable. |
| `pangrupa-bundle` | Build-time release asset generator. |

The UI uses a warm four-colour palette in both light (default) and dark themes: sand (`#E4E0E1`), linen (`#D6C0B3`), espresso (`#493628`), and clay (`#AB886D`).

Additional documentation: [docs/core.md](docs/core.md), [docs/geometry.md](docs/geometry.md), [docs/rendering.md](docs/rendering.md), [docs/design.md](docs/design.md), and [docs/ux.md](docs/ux.md).

## Safety and limits

- **No script I/O.** `.pgs` scripts cannot access files, the network, the clock, or random generators. `import`, `open`, `eval`, `exec`, and `random` are rejected during static checking.
- **Bounded execution.** Limits default to 20,000 source characters, 2,000,000 interpreter steps, 200,000 loop iterations, call depth 64, evaluation depth 600, and a 60 s wall-clock timeout (`execTimeoutSeconds`).
- **Bounded turns.** Automatic repair stops after `repairMaxRounds` (default 3) or when `turnBudgetSeconds` (default 900 s) expires. Only one turn runs per part at a time.
- **Safe cancellation.** Pressing **Stop** cancels the in-flight request without starting further repairs or overwriting the last good model.
- **Attachment validation and secret redaction.** Uploaded photos and STLs are checked for size, format, and type (`maxSTLMB`, default 20 MB). Data URLs are redacted from errors and API keys are never printed.

## Data locations

| Item | Linux | macOS | Windows |
|---|---|---|---|
| Settings | `~/.config/pangrupa/settings.json` | `~/Library/Application Support/Pangrupa/settings.json` | `%APPDATA%\Pangrupa\settings.json` |
| Parts and models | `~/.config/pangrupa/data/` | `~/Library/Application Support/Pangrupa/data/` | `%APPDATA%\Pangrupa\data\` |

Inside the data directory: `journal.jsonl` (append-only conversation and part log), `owner.txt` (local installation id), `models/<owner>/<model>/` (`model.stl`, `model.3mf`, `model.step`, `model.glb`, `model.pgs`), and `vision_capabilities.json` (endpoint-hashed vision probe cache).

## Development

```sh
swift build                  # debug build
swift build -c release       # release build
swift test                   # run the full test suite
swift run pangrupa-cli doctor
swift run pangrupa-cli run examples/scandi-nightstand.pgs --out build/
swift run pangrupa-cli ask "a minimalist Scandinavian nightstand, 350 x 300 x 550 mm" --offline-demo
swift run pangrupa-cli profile build/model.stl
swift run pangrupa-cli render examples/scandi-nightstand.pgs --out build/preview.png --ortho build/views
```

Preview and demo flags for the desktop app:

```sh
swift run pangrupa --demo
swift run pangrupa --preview model
swift run pangrupa --preview chat --reduce-motion
```

`--preview` accepts `empty`, `chat`, `model`, `running`, `guides`, `settings`, `acp`, `narrow`, `error`, `repaired`, `attach`, `photo`, `busy`, `saved`, `light`, or `dark`. Run `Packaging/visual-check.sh` on Linux to capture and verify the screenshot set.

## Credits and third-party libraries

### Upstream inspiration

Pangrupa is built based on **[mnft](https://github.com/nanassound/mnft)** by [Nanas Sound](https://www.nanas.ee), licensed under the **Apache License 2.0**. The chat-to-CAD workflow, multi-provider LLM client design, turn and automatic repair pipeline, journal-backed local storage, and STL reverse-engineering flow originate from `mnft`.

### Core and direct libraries

| Library | Version | Role | License |
|---|---|---|---|
| [Manifold](https://github.com/elalish/manifold) | 3.5.5 (vendored in `Sources/CManifold`) | In-process C++17 CSG geometry kernel | [Apache License 2.0](Sources/CManifold/manifold/LICENSE) |
| [SwiftCrossUI](https://github.com/moreSwift/swift-cross-ui) | 0.11.0 | Cross-platform declarative Swift UI framework | MIT License |
| [swift-image-formats](https://github.com/stackotter/swift-image-formats) | 0.6.1 | Image decoding and encoding for UI bitmaps | MIT License |
| [AndroidKit](https://github.com/moreSwift/AndroidKit) | 0.8.1 | Pinned for cross-platform SwiftCrossUI dependency graph resolution | MIT License |
| [swift-android-native](https://github.com/swift-android-sdk/swift-android-native) | 2.0.1 | Pinned for cross-platform SwiftCrossUI dependency graph resolution | Apache License 2.0 |

### System and platform libraries

| Library / framework | Role | License |
|---|---|---|
| [GTK 4](https://www.gtk.org/) (`libgtk-4`) | Linux desktop UI toolkit (via SwiftCrossUI `GtkBackend`) | LGPL-2.1-or-later |
| [Cairo](https://www.cairographics.org/) (`libcairo`) | 2D graphics and text rendering on Linux | LGPL-2.1-or-later / MPL-1.1 |
| OpenGL / OpenGL ES 3.0 (`COpenGL` / `libGL`) | Hardware-accelerated 3D viewport on Linux (X11 and Wayland) | Platform library |
| AppKit (macOS) and WinUI 3 / Windows App Runtime (Windows) | Native desktop UI backends via SwiftCrossUI | Platform frameworks |

### Bundled typography and icons

| Asset | Role | License |
|---|---|---|
| [Inter](https://github.com/rsms/inter) | Bundled UI typeface | [SIL Open Font License 1.1](Sources/PangrupaDesign/Resources/Fonts/OFL.txt) |
| [Hugeicons](https://hugeicons.com/) | Bundled UI iconography | [MIT License](Sources/PangrupaDesign/Resources/Hugeicons-LICENSE.txt) |

<details>
<summary>Transitive Swift Package dependencies (20)</summary>

| Package | Version | License |
|---|---|---|
| [libjpegturbo](https://github.com/stackotter/libjpegturbo) | 0.1.4 | MIT License |
| [libpng](https://github.com/the-swift-collective/libpng) | 1.6.46 | PNG Reference Library License v2 |
| [libwebp](https://github.com/the-swift-collective/libwebp) | 1.4.2 | BSD 3-Clause License |
| [swift-argument-parser](https://github.com/apple/swift-argument-parser) | 1.8.2 | Apache License 2.0 |
| [swift-collections](https://github.com/apple/swift-collections) | 1.7.8 | Apache License 2.0 |
| [swift-issue-reporting](https://github.com/pointfreeco/swift-issue-reporting) | 2.1.2 | MIT License |
| [swift-java](https://github.com/stackotter/swift-java) | 0.5.1 | Apache License 2.0 |
| [swift-java-jni-core](https://github.com/swiftlang/swift-java-jni-core) | 0.5.1 | Apache License 2.0 |
| [SwiftJavaLang](https://github.com/stackotter/SwiftJavaLang) | 0.3.0 | MIT License |
| [SwiftKotlin](https://github.com/stackotter/SwiftKotlin) | 0.3.0 | MIT License |
| [swift-log](https://github.com/apple/swift-log) | 1.18.0 | Apache License 2.0 |
| [swift-macro-toolkit](https://github.com/stackotter/swift-macro-toolkit) | 0.9.0 | Apache License 2.0 |
| [swift-mutex](https://github.com/swhitty/swift-mutex) | 0.0.6 | MIT License |
| [swift-observation-polyfill](https://github.com/moreSwift/swift-observation-polyfill) | 0.1.1 | MIT License |
| [swift-subprocess](https://github.com/swiftlang/swift-subprocess) | 0.5.0 | Apache License 2.0 |
| [swift-syntax](https://github.com/swiftlang/swift-syntax) | 603.0.2 | Apache License 2.0 |
| [swift-system](https://github.com/apple/swift-system) | 1.9.1 | Apache License 2.0 |
| [swift-winui](https://github.com/moreSwift/swift-winui) | 0.2.2 | BSD 3-Clause License |
| [xctest-dynamic-overlay](https://github.com/pointfreeco/xctest-dynamic-overlay) | 1.13.1 | MIT License |
| [zlib](https://github.com/the-swift-collective/zlib) | 1.3.3 | zlib License |

</details>

## License

Pangrupa is licensed under the **[MIT License](LICENSE)**.

Pangrupa is derived from [mnft](https://github.com/nanassound/mnft) (Apache License 2.0) and bundles third-party components under their own respective licenses: [Manifold](Sources/CManifold/manifold/LICENSE) (Apache License 2.0), [Inter](Sources/PangrupaDesign/Resources/Fonts/OFL.txt) (SIL Open Font License 1.1), and [Hugeicons](Sources/PangrupaDesign/Resources/Hugeicons-LICENSE.txt) (MIT License). See [NOTICE](NOTICE) for attribution details.
