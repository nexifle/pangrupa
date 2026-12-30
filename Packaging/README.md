# Packaging Pangrupa

Everything needed to turn a clean checkout into an installer a user can
double-click. All scripts live under `Packaging/`; nothing outside this folder
is a script, and nothing here runs at app runtime.

```
Packaging/
  linux/
    build-appimage.sh          AppImage + .deb + .tar.gz   -> Packaging/out/
    install-desktop-entry.sh   adds Pangrupa to the current user's menu
  macos/
    build-app.sh               Pangrupa.app (ad-hoc signed)
    build-dmg.sh               Pangrupa-<version>.dmg      -> Packaging/out/
  windows/
    build-zip.ps1              Pangrupa-<version>-windows-x64.zip -> Packaging\out\
  visual-check.sh              the screenshot harness: captures and verifies
                               the whole state set under Xvfb
  out/                         build output (git-ignored)
  out/visual/                  the captured frames + their manifest
```

`Packaging/out/` is generated: every script clears and rebuilds its own staging
folder, so re-running is safe and never mixes old and new files.

## Local trial package (Mode B, separate from the desktop installers)

Local builds use Swift 6.4.4, C++17, Node 24 and npm. The scripts stage a
Local-only SwiftPM workspace in `.build/local-package` using the same lockfile
versions but no SwiftCrossUI, Android, WinUI or GTK development dependencies.
Keep `Package.resolved` in the checkout. Desktop builds still use the normal
repository manifest and lock. See [native checks](../docs/fase-6-1-local.md).

```sh
sh Packaging/build-local.sh release
sh Packaging/out/local/install-local.sh     # Linux only; optional per-user shortcut
Packaging/out/local/bin/pangrupa            # open the browser
Packaging/out/local/bin/pangrupa --help     # terminal commands
Packaging/out/local/bin/pangrupa serve --help
```

A Linux release also produces `Packaging/out/Pangrupa-Local-trial-linux-<arch>.tar.gz`.
The build requires `readelf` (binutils) and static Swift libraries; regular Linux
system libraries are still required. The archive contains only `local/bin/pangrupa`,
its CLI symlink, an icon and the optional shortcut installer. The executable alone
contains the Swift runtime, UI, prompts and skills. Debug builds require Swift.
Keep `Packaging/out/local` together or move it before installing the shortcut.
The Linux launcher loads GTK 3 at runtime for the optional tray. On GNOME Wayland,
enable the AppIndicator extension and install `libayatana-appindicator3-1` (Ubuntu).
Use the icon menu to **Open** a new tab or **Quit** Local. On X11, an XEmbed panel
also supports opening a tab with a primary click. Without a tray, launch the shortcut
again to reopen Local or quit from web Settings. CLI and `serve --no-open` need
neither GUI library.

Optional manual tray check: launch Local in a test account on GNOME Wayland.
Confirm a single Pangrupa icon appears, close the browser tab, and choose **Open**.
The new tab should load the same workspace on the same port. Choose **Quit** and
check that the icon disappears and the port closes. Repeat on Xfce/X11, checking
both primary click and the right-click menu.

On macOS the shell build creates `Pangrupa-Local-trial-macos-<arch>.zip`.
Extract `Pangrupa Local.app` and run `Contents/MacOS/pangrupa` for the CLI.
The bundle is ad hoc signed, **not** Developer ID signed or notarized.

On Windows, use PowerShell 7 and `./Packaging/windows/build-local.ps1`.
Extract `Pangrupa-Local-trial-windows-x64.zip` on NTFS. Run
`./local/install-local.ps1` to create the CLI hard link and Start menu shortcut.
This trial requires the compatible system Swift runtime on PATH. No runtime
DLLs are included. The Windows and macOS packages await native verification.

On Linux and macOS, `bin/pangrupa-cli` is a symlink to the same executable.
Replace the command name with `pangrupa` when passing subcommands. Invoking the
alias without arguments still prints CLI usage and exits 2. Don't put the trial
package ahead of the desktop install in your system PATH. The CLI and browser
share `~/.pangrupa-local/v1`; see [local API](../docs/api-local.md) for isolated
settings and workspace selection.

From `Packaging/out/local/bin`, use the saved provider without a desktop session:

```sh
./pangrupa models
./pangrupa models --json
./pangrupa settings set thinking on
./pangrupa settings set effort high
./pangrupa ask 'Make a 40 mm cube' --model gemini-4-neon --effort high
./pangrupa ask 'Make a 40 mm cube' --model gemini-4-neon-high
```

The last two examples require an agy profile advertising that variant. `models`
queries HTTP `/models` or the configured ACP agent without sending a prompt.
The table groups agy variants; `-` means no reported effort levels. JSON keeps
full IDs under `models` (`id`, `base`, `efforts`, `name`). Model options apply
only to this turn and its repairs, ahead of saved choices and provider defaults.
`--vision-model ID` selects the HTTP route for image requests. `--thinking`
accepts `on`, `off` or `default`; `--effort` accepts `low`, `medium`, `high`,
`xhigh`, `max` or `default` where supported. Reset effort to `default` before
disabling thinking. Incompatible explicit choices fail. Changing the active
provider, agent or HTTP model via `settings set` resets reasoning choices.
`--offline-demo` rejects provider overrides and never contacts the provider.

To check an extracted package with the Web Playwright dependencies and Chrome installed:

```sh
PANGRUPA_BROWSER=chrome node Packaging/check-local.mjs Packaging/out/local/bin/pangrupa
node Packaging/check-models.mjs Packaging/out/local/bin/pangrupa
```

The smoke test uses a fresh directory under `PANGRUPA_TEST_DIR` (default
`~/.cache/pangrupa-tests`), no real provider or desktop session, and keeps
screenshots and command output files there for review.
The model check runs a loopback HTTP fixture and a disposable ACP agent,
including a failed first build that forces a repair with the same overrides.

For the [Linux rollback drill](../docs/fase-6-rilis.md), also install `dbus-daemon`,
`gnome-keyring-daemon` and `secret-tool` and supply two trusted, extracted packages:

```sh
node Packaging/linux/check-rollback.mjs /path/to/local /path/to/Pangrupa-0.1.0-linux-x86_64
```

This creates a disposable home and a private session bus, generates a legacy
project, imports a copy into Local, migrates a synthetic key with consent and
checks recovery via the legacy CLI with a process-only key. No live provider,
user journal or desktop keyring is needed. It tests the old snapshot, not a
reverse conversion of projects created in Local.

## What the user does

| Platform | Artifact | Steps |
|---|---|---|
| Linux | `Pangrupa-<version>-x86_64.AppImage` | Mark executable, double-click. |
| Linux | `pangrupa_<version>_amd64.deb` | Double-click (or `apt install ./…`), start from the application menu. |
| Linux | `Pangrupa-<version>-linux-x86_64.tar.gz` | Unzip, run `bin/pangrupa`; `./install-desktop-entry.sh` adds the menu entry. |
| macOS | `Pangrupa-<version>.dmg` | Open, drag Pangrupa to Applications, launch. |
| Windows | `Pangrupa-<version>-windows-x64.zip` | Unzip, double-click `Install Pangrupa.cmd`, start from the Start menu. |

Nothing asks for a terminal, an environment file or a separate runtime: the
Swift runtime libraries the binaries link against and the SwiftPM resource
bundles (the model prompts in `Pangrupa_PangrupaCore.bundle`, the fonts in
`Pangrupa_PangrupaDesign.bundle`) are bundled inside every artifact, and the
launchers (`AppRun`, `bin/pangrupa`, the `.dmg`) point at them.
The one thing the user does add is their model provider, in the app's Settings
screen on first run: an API key for OpenAI or Anthropic, or — for the `acp`
provider — any Agent Client Protocol server, added as an agent profile (command,
args, optional model). The seeded profile runs an installed Antigravity CLI
(`agy acp --stdio`), which signs in with its own CLI; no installer ships or
needs a model runtime or an agent binary, the app only invokes the user's own.

## Building each artifact

### Linux

```sh
./Packaging/linux/build-appimage.sh          # builds the release binaries too
SKIP_BUILD=1 ./Packaging/linux/build-appimage.sh   # reuse the last release build
```

What it does, in order:

1. `swift build -c release --product <name>` for `pangrupa`, `pangrupa-cli` and
   `pangrupa-bundle` — one invocation each, because SwiftPM builds only one
   product when several `--product` flags are given.
2. Generates the assets with the tool it just built:
   `pangrupa-bundle icons --out …` (16 … 512 px PNGs from the brand emblem) and
   `pangrupa-bundle desktop …` (an entry for `/opt/pangrupa/bin/pangrupa` for
   packages, and one with a plain `Exec=pangrupa` for the AppImage).
3. Copies the Swift runtime libraries the binaries link against out of the
   toolchain (`…/usr/lib/swift/linux`) into `lib/pangrupa`, and every
   `*.bundle` SwiftPM emitted next to the binaries (the `Bundle.module` accessor
   looks in the executable's own folder, and aborts when the bundle is missing).
4. Assembles the install layout used by all three artifacts:

   ```
   bin/pangrupa, bin/pangrupa-cli        launchers (set LD_LIBRARY_PATH, exec lib/pangrupa/*)
   lib/pangrupa/pangrupa, pangrupa-cli   the real binaries
   lib/pangrupa/*.so                     the Swift runtime
   lib/pangrupa/*.bundle                 SwiftPM resources (prompts, fonts)
   share/applications/pangrupa.desktop
   share/icons/hicolor/<N>x<N>/apps/pangrupa.png
   ```

5. **AppDir** — `Packaging/out/Pangrupa.AppDir/`: the layout under `usr/`, plus
   `pangrupa.desktop`, `pangrupa.png`, `.DirIcon` and `AppRun`.
6. **Tarball** — always built: `Pangrupa-<version>-linux-<arch>.tar.gz` with the
   layout above, `install-desktop-entry.sh` and a short `README.txt`.
7. **`.deb`** — when `dpkg-deb` exists: the layout under `/opt/pangrupa`,
   `/usr/bin/pangrupa` symlinks, the desktop entry and icons in the standard
   system paths, `Depends: libgtk-4-1, libcurl4 | libcurl4t64, libxml2` (the
   window backend is GTK 4). Skipped with a message when `dpkg-deb` is missing.
8. **AppImage** — when `appimagetool` can be found or downloaded into
   `${XDG_CACHE_HOME:-~/.cache}/pangrupa-packaging`. With no network the step is
   skipped and the script prints the URL to fetch; the tarball and `.deb` are
   already there.

`install-desktop-entry.sh` writes only inside `$HOME`:

```
~/.local/share/applications/pangrupa.desktop
~/.local/share/icons/hicolor/<N>x<N>/apps/pangrupa.png
```

It finds the app by itself (`bin/pangrupa` in the tarball, `/opt/pangrupa/bin/pangrupa`
after a `.deb` install, or a development build). For icons it looks in the
folder it was started from (`icons/`, or `share/icons/hicolor/` in the tarball),
then at the set `build-appimage.sh` generated (`Packaging/out/stage/icons`), and
otherwise generates them with `pangrupa-bundle icons` into
`~/.cache/pangrupa-packaging/icons`. It writes the entry with
`pangrupa-bundle desktop` when that tool is available (the bundle in the tarball,
a build, or `/opt/pangrupa/bin`) and falls back to the same entry text with
absolute paths when it is not, then refreshes the desktop and icon caches if the
tools for it are installed.

Run it from the extracted tarball as `./install-desktop-entry.sh` (it carries a
`#!/usr/bin/env bash` line, so start it directly rather than with `sh`).

### macOS

```sh
./Packaging/macos/build-app.sh      # Packaging/out/Pangrupa.app
./Packaging/macos/build-dmg.sh      # Packaging/out/Pangrupa-<version>.dmg
```

`build-app.sh` (must run on macOS: it needs `iconutil` and `codesign`):

1. Builds the release binaries.
2. Creates `Pangrupa.app/Contents/MacOS/{pangrupa,pangrupa-cli}`,
   `Contents/Info.plist` from `pangrupa-bundle plist`, `Contents/PkgInfo`,
   `Contents/Resources/AppIcon.icns` from `pangrupa-bundle icons --appiconset`
   plus `iconutil`, and copies the `*.bundle` SwiftPM resources into
   `Contents/Resources` (`Bundle.main.resourceURL` is the first place the
   generated accessor looks).
3. Copies `LICENSE` and `README.md` into `Contents/Resources`.
4. Signs ad-hoc (`codesign --force --deep --sign -`) so the app runs on the
   machine that built it. Distributing to other people needs a Developer ID and
   notarisation — deliberately out of scope here; `build-app.sh` says so.

`build-dmg.sh` calls `build-app.sh` (unless `SKIP_APP=1`), stages
`Pangrupa.app` + an `Applications` symlink + a short `Read Me.txt`, and creates a
compressed disk image with `hdiutil`.

### Windows

```powershell
pwsh -File Packaging\windows\build-zip.ps1
$env:SKIP_BUILD = "1"; pwsh -File Packaging\windows\build-zip.ps1
```

Must run on Windows. It builds the release binaries, asks `pangrupa-bundle icons`
for the PNG set, then

- assembles `Pangrupa.ico` from the PNG frames (a hand-written ICO container
  with PNG images for 16, 32, 48, 64, 128 and 256 px, each frame checked with
  .NET `System.Drawing` before it is embedded),
- copies `pangrupa.exe`, `pangrupa-cli.exe`, `pangrupa-bundle.exe`, the Swift
  runtime DLLs that sit next to `swift.exe` in the toolchain and any `*.bundle`
  folder SwiftPM emitted next to the binaries,
- writes `install.ps1` (creates a Start-menu and a desktop shortcut with
  `WScript.Shell`; no administrator rights) and `Install Pangrupa.cmd`, a
  double-clickable wrapper that runs it with `-ExecutionPolicy Bypass`,
- writes `README.txt` and zips the folder into
  `Packaging\out\Pangrupa-<version>-windows-x64.zip`.

The Windows desktop app is built on the WinUI 3 backend and needs the Microsoft
Windows App Runtime on the machine; the zip's `README.txt` says so.

## The screenshot set (`visual-check.sh`)

The release evidence for the UI. It starts the real app under Xvfb with the
Cairo renderer, waits for the state the app reports in `.preview-ready`, and
captures the window with ImageMagick. No test hooks: the `i-*` frames come from
real pointer clicks and real typed keys sent with `xdotool`.

```sh
sh Packaging/visual-check.sh            # probe, every state, verify, smoke, verify
sh Packaging/visual-check.sh <state>    # one frame
sh Packaging/visual-check.sh verify     # re-check the frames already captured
sh Packaging/visual-check.sh check      # validate STATES, print state -> --preview
sh Packaging/visual-check.sh probe      # only the input probe
sh Packaging/visual-check.sh --help     # the state list and the resolved table
PANGRUPA_SHOTS=~/pangrupa-shots sh Packaging/visual-check.sh chat   # another output dir
```

**A frame name is not always a `--preview` name.** The app draws the previews it
declares in `enum PreviewState` (`Sources/pangrupa/DemoSupport.swift`) and falls
back to `.chat` for any other name, so a typo that reached `--preview` would
produce a valid-looking, wrong frame. Two guards against that: the script keeps
one **state → preview table** (`preview_for`), with `guides-off`, `guides-dark`,
`1024`, `wide1100`, `shrink`, `smoke`, `probe` and the `i-*` frames driven from a
base preview by a click, a key or a resize; and before anything is built or
launched it reads the `PreviewState` cases **out of the app's own source** and
refuses any state that is neither one of them nor one of the driven frames
(`unknown state: …`, exit 2). `check` runs exactly that preflight. The dispatch's
fallback asserts the same thing again at capture time, and the `.preview-ready`
marker the app writes is asserted to equal the preview that was asked for — so a
silent fallback fails the run instead of being published. `all` prints the
resolved `state -> --preview` table at the top of its log.

It needs `xvfb-run`, `xdotool`, ImageMagick (`import`, `identify`, `convert`)
and a built debug app. Every run that captures frames **builds first**
(`swift build`, aborted unless it reports `Build complete!`), then **snapshots
the binary** — a copy of `pangrupa` plus its `*.bundle` folders into
`Packaging/out/visual/.bin/` — and shoots every frame from that copy. SwiftPM
rebuilds in place, and a pass that read `.build/debug/pangrupa` directly ended
up with half its frames from a newer build; the snapshot cannot change under
the pass.

`Packaging/out/visual/.manifest` records the pass: `when` it started, the
`binary` md5 (the snapshot, which is the build's), `built` (that binary's
timestamp), `shot_from` (the snapshot path, so every frame's executable is still
there to inspect), `newer` (anything in `Sources/` newer than the binary — the
stale-build check), and at the end `done`, the current `workspace` binary md5,
then `frames` (how many the pass published) followed by one `frame <name>  <md5>`
line per frame in capture order, and a `note` when the workspace was rebuilt
during the pass (harmless: the frames came from the snapshot). Each PNG's own
mtime is the moment it was taken, so the manifest, the hash table and the files
agree on one binary and one timestamp per frame. A set captured from a stale
binary — the one failure mode that produces convincing but wrong evidence — is
visible at a glance.

**States** (the `--preview` the app is asked for in brackets where it differs
from the frame name; `check` prints the same table):

| Frame | What it shows |
|---|---|
| `empty` | A fresh data dir, no parts, the suggestion cards |
| `chat` / `light` | The seeded part in the default light theme |
| `running` | A turn frozen in flight: running card, progress chip, spinner |
| `model` | The studio focus: export menu open, dimensions disclosed |
| `guides` | A part built with precision guides: dimension lines in the viewer |
| `guides-off` (`guides`) | The same part after clicking the dock's guides toggle: no guide pixels |
| `guides-dark` (`guides`) | The same part after the theme toggle: clay lines, ink labels on the dark field |
| `dark` | The same part in the dark theme |
| `settings` | The settings sheet |
| `acp` | The settings sheet with the ACP provider selected |
| `error` | A failed turn: error banner, try again, error detail |
| `repaired` | A turn whose first script failed and whose repair round built the part: the repaired note |
| `attach` | Attachments waiting in the composer |
| `photo` | A sent photo and a photo still attached |
| `busy` | A send refused while a turn runs |
| `saved` | The settings sheet in the `Saved` state |
| `1024`, `wide1100`, `shrink` (`chat`) | The same part at 1024×720, at 1100×760, and after a live resize down to 1100×760 |
| `narrow` (`chat`) | The tabbed layout in an 820×900 window |
| `smoke-1…5` (`chat`) | One real interaction per step: type, Send, reply arrives, open Settings, Save |
| `i-theme` | After clicking the theme toggle: the window is dark |
| `i-typed` | After typing `a rounded name tag`: the text is in the field |
| `i-send` | After clicking Send: the turn went out |
| `i-suggestion` (`empty`) | After clicking a suggestion card: the composer is filled |
| `i-copy` | After clicking Copy: the 1.2 s acknowledgement |
| `i-dock` | After clicking the guides toggle |
| `i-export` | After clicking Export: the menu is open |
| `i-new` | After clicking + New: a fresh part |
| `i-saved` | After clicking Save: the footer reads `Saved` |
| `i-cancel` | After clicking Cancel: the chat view, unchanged |

The `i-*` and `smoke` frames open no preview state of their own: they start
from the seeded chat view and are driven by the pointer. The control positions
are the constants at the top of the script (a 1440×900 frame); every interaction
asserts that the frame changed, so a control that moves fails the run instead of
silently doing nothing.

**What is checked as the frames are taken**

- the window appears and the app reaches the requested `.preview-ready` state;
- the process is alive **before and after every capture**, and the window still
  exists — a crash yields no frame rather than a black or half-painted one;
- in the smoke run, the app is still alive 6 s after the reply, outliving the
  transcript's follow timer (a crash there once slipped past an early frame);
- the frame is not one flat colour (at least 32 distinct colours);
- `probe` (the first step of `all`) measures three gestures in changed PNG
  bytes — type into the composer, click the theme toggle, open Settings last
  (it is a modal on a scrim) — and fails the run on a 0-byte gesture, so the
  smoke steps cannot pass for the wrong reason;
- typed text is verified by counting the dark pixels in the composer's text
  area, and re-typed if the field stayed empty (`xdotool type` drops keys on
  this toolkit about half the time; one `xdotool key` per character lands);
- `verify` fails when two different frames are byte-identical, except inside one
  of seven light allow-listed classes, each the same picture reached two ways:
  `chat` / `light` / `i-cancel` (the unchanged light chat view), `dark` /
  `i-theme`, `wide1100` / `shrink` (a live resize reaches the layout a launch at
  that size does; allow-listed as one picture, never asserted byte-equal),
  `model` / `i-export` (the export menu), `saved` / `i-saved` (the save ack),
  `i-typed` / `smoke-1-typed` (typing into the composer, which differ only by the
  caret's blink phase) and `i-send` / `smoke-2-sent` (the frame just after Send,
  byte-identical or not depending on the indicator and caret phase).
  `chat` and `light` are one view drawn by one `--preview chat`; when the
  composer caret happens to be in the other blink phase the two PNGs differ by
  those 17 pixels (x 332, y 838–854), so the byte comparison does not see them
  as a pair — same picture either way, and `verify` allows the identical case.

Frames land in `Packaging/out/visual/` with `.hashes` (one row per frame),
`.last-hashes` (hash → name, what `verify` reads) and `.log-<state>.txt` per
state — the app's own log, which is where a crash's backtrace is found.
Run `all` only after saving any local evidence you need. It removes earlier
frames, hash tables, logs and scratch images before starting. Review the new
images locally; they are not published with the documentation.

## What could not be verified here

The release machine for this tree is Linux x86_64. `build-appimage.sh` and
`install-desktop-entry.sh` were run and their artifacts checked; the macOS and
Windows scripts were reviewed line by line but not executed, because
`iconutil`/`codesign`/`hdiutil` only exist on macOS and WinUI/Swift on Windows
needs a Windows host. Expect the first run on a Mac to need nothing more than a
`chmod +x` on the two scripts, and the first run on Windows to confirm where the
toolchain keeps its runtime DLLs (`swift build --show-bin-path` and the folder
next to `swift.exe`).

## Where Pangrupa keeps its files

| | Linux | macOS | Windows |
|---|---|---|---|
| Settings | `~/.config/pangrupa/settings.json` | `~/Library/Application Support/Pangrupa/settings.json` | `%APPDATA%\Pangrupa\settings.json` |
| Data | `~/.config/pangrupa/data/` | `~/Library/Application Support/Pangrupa/data/` | `%APPDATA%\Pangrupa\data\` |
| Models | `<data>/models/<owner>/<model>/` | same | same |
| Journal | `<data>/journal.jsonl` | same | same |
| Owner id | `<data>/owner.txt` | same | same |

Each model folder holds `model.stl`, `model.step`, `model.glb` and `model.pgs`;
`<data>/vision_capabilities.json` is the cached image-capability answer (endpoint
and model identity, never the key). `PANGRUPA_DATA_DIR` moves the data directory;
`PANGRUPA_API_KEY` is a developer fallback for the key — neither is needed for a
normal install, because the settings screen edits the JSON file directly. The
settings file itself lives beside the data directory, not under it.

## Version numbers and assets

The version lives in one place: `PangrupaProduct.version` in
`Sources/PangrupaCLIKit/BundleAssets.swift` (`0.1.0`). The packaging scripts read
it from that file with `sed`/`Select-String`, so bumping it there renames every
artifact, and `pangrupa-bundle plist`/`pangrupa-cli doctor` report the same
value.

The brand emblem and the PNG encoder are Swift code in the repository
(`PangrupaDesign.Emblem`, `PangrupaGeometry.PNG`), so the icon set is generated,
never checked in: `pangrupa-bundle icons` writes it, and the app draws the same
emblem in its top bar.
