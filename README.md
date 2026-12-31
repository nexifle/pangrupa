# Pangrupa

English | [Bahasa Indonesia](README.id.md)

Build parametric 3D models in your browser from a prompt or an editable `.pgs` script. Inspect dimensions, volume and printability, then export **STL, 3MF, STEP or GLB**. You can build and export without an AI account.

| | Pangrupa Web (A) | Pangrupa Local (B) |
|---|---|---|
| Start | Open a static HTTPS deployment | Launch `pangrupa` to open the embedded workspace in your browser |
| CAD | Swift and Manifold in a WebAssembly worker | Native Swift and Manifold on your machine |
| Projects | Browser storage for this site and profile | Local files shared with the CLI |
| Optional AI | Direct requests to compatible APIs, subject to browser policy | Requests through the loopback server, or a locally installed ACP agent |

Both modes use the same React workspace. The viewport tries WebGPU, then WebGL2, with a CPU rasterizer as fallback. See the [workspace guide](docs/ux.md) and [rendering notes](docs/rendering.md).

## Screenshots

| [Lens adapter](examples/lens-adapter.pgs) with guides · Web | [Nightstand](examples/scandi-nightstand.pgs) in dark mode · Local |
|---|---|
| ![Canon EF to Fujifilm X adapter with dimensions](docs/screenshots/guides.png) | ![Nightstand with open shelves and tapered legs](docs/screenshots/dark.png) |
| **Export menu · Web** | **New workspace · Web** |
| ![Lens adapter with export formats](docs/screenshots/model.png) | ![Empty workspace before the first build](docs/screenshots/empty.png) |
| **Settings · Web** | **Narrow workspace · Local** |
| ![Provider settings before configuration](docs/screenshots/settings.png) | ![Conversation and nightstand side by side](docs/screenshots/narrow.png) |

[Reproduce the gallery](docs/ux.md#reproduce-the-gallery-and-interaction-checks) with the example scripts and simulated provider replies.

## First model

Choose **Open editor** in the empty viewport or **Edit script** in the toolbar, paste this example and click **Build**. Dimensions are in millimetres, with Z up.

```pgs
let width = 64
let plate = Box(width, 36, 14)
let part = plate - Cylinder(10, 40)
dimensions()
```

Change `width` and rebuild. Drag to orbit, scroll to zoom, and check **Inspector** for dimensions and a watertight mesh. Guides are display-only. Verify tolerances and safety before fabrication. For profiles, sweeps, threads and boolean operations, see the [language reference](docs/script-language.md) and [examples](examples/).

**Save** before choosing **Export → Saved project**. Use **Import project** in either mode to open the `.pangrupa.json` backup as a copy. Export the script separately for unsaved edits. Backups include conversation text and references, so check them before sharing. Browser data can be evicted; keep an external copy.

## Run Local

Use a trusted package for your platform. On Linux, extract `Pangrupa-Local-<version>-linux-<arch>.tar.gz` into a new directory and run `local/bin/pangrupa`. Optionally run `sh local/install-local.sh` from the extraction directory to register a shortcut. Keep the extracted folder in place. The shortcut installer does not overwrite a different installation.

Closing a tab leaves the server running. Launch Pangrupa again or choose **Open** from the tray to reopen it. Choose **Quit** in Settings or the tray to stop the server. On Linux, only the optional tray uses GTK 3 at runtime; GNOME Wayland may also need AppIndicator support. No GTK development headers are needed. Keep the private launch URL to yourself.

See [packaging and installation](Packaging/README.md) for Linux, macOS and Windows. Native macOS and Windows validation is still pending. Build from source with Swift 6.4.4, a C++17 compiler, Node.js 24 and npm:

```sh
# Linux / macOS, from the repository root
sh Packaging/build-local.sh release
Packaging/out/local/bin/pangrupa
```

The package script installs locked Web dependencies and builds `Web/dist/local` before SwiftPM embeds it. Do not rebuild the frontend during embedding. For Windows, run `pwsh -File Packaging/windows/build-local.ps1` on Windows. The `pangrupa-bundle` helper generates packaging assets and is not part of the installed application.

## Run Web

On Linux x86_64 with the same toolchain, prepare the WASI and Emscripten SDKs and build the static site:

```sh
bash Packaging/setup-wasm.sh
npm --prefix Web ci
npm --prefix Web run build:web
```

Serve `Web/dist/web/` over HTTPS with `application/wasm` for `.wasm` files. Load the CAD engine online before relying on offline editing. See [deployment, offline use and recovery](docs/web-offline.md) for cache updates and storage limits.

## Optional AI and privacy

In **Settings**, select OpenAI Chat Completions, OpenAI Responses or Anthropic. Verify the endpoint, enter your API key and select a model. One model handles text and images by default. Enable **Separate vision model** if needed. Ask for a part, attach images if useful, and review the generated script. The configured provider receives prompt context and attachments; automatic repairs may send the failed script and error back to it.

Web keeps provider settings in memory by default. Optional password encryption protects saved settings at rest, not against malicious scripts while unlocked. If the browser or provider blocks direct access, use Local. Local offers system credential storage where available or session-only keys. Only Local can launch a trusted ACP agent over stdio. No agent, model or API key is included.

## Command line and existing projects

Add the package's `bin` directory to `PATH` or use the full executable path. CLI commands do not start the server. `pangrupa-cli` is a compatibility alias where provided, not a separate Swift product.

```sh
pangrupa run examples/scandi-nightstand.pgs --out build/
pangrupa render examples/lens-adapter.pgs --out preview.png
pangrupa ask "a Scandinavian nightstand" --offline-demo --out build/demo
pangrupa sessions --json
pangrupa doctor
pangrupa --help
```

Use `show` to inspect a session, `profile` for STL analysis, `models` to query the provider and `settings` for configuration. `ask` without `--offline-demo` uses your provider. Local and the CLI share `~/.pangrupa-local/v1` by default. For isolation, set `PANGRUPA_DATA_DIR` on both processes. See [Local API](docs/api-local.md).

**Older journal projects:** stop both applications and back up the old data directory. Run `pangrupa serve --import /path/to/copy` once against a **copy** containing `owner.txt` and `journal.jsonl`. Each invocation adds new projects. Check the recovered scripts and history before retiring the old installation. The journal did not retain original photo or STL files.

## Development

After building both modes, run the following with Playwright Chromium available (or set `PANGRUPA_BROWSER=chrome` for installed Chrome):

```sh
swift test
npm --prefix Web run check
npm --prefix Web test
export PANGRUPA_TEST_BINARY="$PWD/Packaging/out/local/bin/pangrupa"
npm --prefix Web run test:wasm
npm --prefix Web run e2e
sh Packaging/visual-check.sh all
```

For a debug executable, build `npm --prefix Web run build:local` first, then `swift build --disable-build-manifest-caching --product pangrupa`. Swift tests alone do not generate the web assets. See [design checks](docs/design.md), [geometry](docs/geometry.md), [core](docs/core.md) and the [migration record](docs/migrasi-web-local.md).

## Credits and third-party libraries

Pangrupa adapts the chat-to-CAD workflow, provider design, repair pipeline, journal storage and STL analysis of [mnft](https://github.com/nanassound/mnft) by [Nanas Sound](https://www.nanas.ee) (Apache 2.0). It bundles [Manifold 3.5.5](Sources/CManifold/manifold/LICENSE) (Apache 2.0), [Inter](Sources/PangrupaDesign/Resources/Fonts/OFL.txt) (SIL OFL 1.1) and [Hugeicons](Sources/PangrupaDesign/Resources/Hugeicons-LICENSE.txt) (MIT).

Local uses Hummingbird, SwiftNIO, Swift WebSocket, HTTP Types, Logging and Service Lifecycle; see [Package.swift](Package.swift) and [resolved versions](Package.resolved). The shared frontend uses React, Base UI and TanStack; see [Web dependencies](Web/package-lock.json) and **Settings → Licenses** for bundled frontend notices. Native launch, tray and credential integration use platform libraries.

## License

[MIT](LICENSE) · [Attribution and third-party notices](NOTICE)
