# Packaging Pangrupa

Pangrupa Web (A) is a static site. Pangrupa Local (B) runs the same workspace
in a browser and supplies a native loopback server, tray and CLI. The packages
below are for verification, not authorization to publish or replace an installation.
Keep the previous package, its checksum and a separate snapshot of compatible
project data. Extract each build into an empty directory. Quit the previous
server before switching packages. Do not restore plaintext credentials.

## GitHub Releases

[PR checks](../.github/workflows/local.yml) run on pull requests without publishing.
[GitHub Release](../.github/workflows/release.yml) runs the same checks when a
`vMAJOR.MINOR.PATCH` tag is pushed. Both include packaged browser smoke tests
and WASM parity. For the full browser suite, build Web and Local first, then run
`npm --prefix Web run e2e -- --grep-invert '(phase6-visual|gallery)\.spec\.ts'`
and `sh Packaging/visual-check.sh all` manually with Playwright Chromium installed.

Restrict creation, updates and deletion of
`v*` tags to trusted maintainers with a GitHub ruleset. Tag only a reviewed commit
whose `Sources/PangrupaCore/AppVersion.swift` matches the version. For example:

```sh
git tag v0.1.0
git push origin refs/tags/v0.1.0
```

Only the publish job gets `contents: write`. It creates a new release with the
Windows x64 Setup EXE, portable Apple Silicon app ZIP, Ubuntu 24.04 amd64 DEB,
Linux x86_64 tar.gz and `SHA256SUMS`. No signing credentials are needed.
Compare the downloaded
file's hash with the release manifest (`sha256sum FILE`, `shasum -a 256 FILE`
or `Get-FileHash FILE`). A checksum detects corruption, not publisher identity.
SmartScreen and Gatekeeper may warn or block launch. Do not disable OS protections.

Install the DEB with `sudo apt install ./pangrupa_0.1.0_amd64.deb` (adjust the
version). To build it locally, extract the release tarball, then run
`sh Packaging/linux/package-deb.sh /path/to/extracted/local` with `dpkg-dev`,
`binutils` and `desktop-file-utils` installed. Library requirements depend on
the distribution used for the build.
## Build from the repository root

Use Swift 6.4.4, a C++17 compiler, Node 24 and npm. Keep `Package.resolved`
and `Web/package-lock.json` in the checkout. On macOS use Xcode 27.1 with its
bundled Swift toolchain. Windows builds require PowerShell 7 and the VS 2022
C++ tools. Neither the build nor the tests require GTK development packages.

```sh
# Local: Linux or macOS. On Windows: pwsh -File Packaging/windows/build-local.ps1
sh Packaging/build-local.sh release
Packaging/out/local/bin/pangrupa --help
Packaging/out/local/bin/pangrupa serve --help

# Web: Linux x86_64, after installing Web dependencies (npm --prefix Web ci).
bash Packaging/setup-wasm.sh
npm --prefix Web run build:web
```

Serve all of `Web/dist/web` over HTTPS; see [the sample Caddyfile](web/Caddyfile).
Do not deploy `dist/local`. Local packaging runs `npm ci` unless you just ran it
and set `PANGRUPA_REUSE_NODE_MODULES=1`. It finishes `build:local` before SwiftPM
embeds the files, then builds `pangrupa` and the build-only `pangrupa-bundle`
from the root manifest. Never rebuild the frontend concurrently. If interrupted,
check no build is active before removing `Packaging/out/.building-local`.
`sh Packaging/build-local.sh debug` only updates the preview, not the archive.

Set the application version in `Sources/PangrupaCore/AppVersion.swift` using
`major.minor.patch` (for example `0.1.1` for a patch). Rebuild the frontend and
native package together. No Git tag is needed. Check Settings, `pangrupa --version`
or the Windows executable's Properties → Details after building.

Archives go into `Packaging/out/`. The version comes from `PangrupaProduct.version`
via `pangrupa-bundle --version`. The build tool also generates the icons and
macOS plist; it is not distributed. Running `pangrupa`
without arguments opens Local. Run `pangrupa --help` for the terminal commands.

## Linux: `Pangrupa-Local-<version>-linux-<arch>.tar.gz`

The build requires `readelf` (binutils) and static Swift libraries; regular Linux
system libraries are still required. The archive contains only `local/bin/pangrupa`,
its CLI symlink, an icon and the optional shortcut installer. The executable alone
contains the Swift runtime, UI, prompts and skills. Debug builds require Swift.

Extract the archive to a permanent location. Run `local/bin/pangrupa` or use
`local/install-local.sh` to add a per-user menu entry. The installer rejects
ambiguous paths and will not replace a different shortcut. To remove it, check
`Exec` in `${XDG_DATA_HOME:-$HOME/.local/share}/applications/com.nexifle.pangrupa.desktop`
before deleting that file. Leave legacy shortcuts and project data intact.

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

## macOS: `Pangrupa-Local-<version>-macos-<arch>.zip`

Extract the ZIP using Finder or `ditto -x -k`. Open `Pangrupa.app` in its own
folder. Do not merge it into a previous app. Use `Contents/MacOS/pangrupa` inside
the app for CLI commands. The bundle is ad hoc signed, **not** Developer ID
signed or notarized.

## Windows installer (x64)

Run `pwsh -File Packaging/windows/build-local.ps1 -Installer` with the official
Swift 6.4.4 x64 distribution and Inno Setup 6.5+ (standard location or `ISCC.exe`
on PATH). This creates `Packaging/out/Pangrupa-<version>-windows-x64-Setup.exe`.
It is unsigned. The GitHub release notes disclose this limitation.

Setup offers English and Indonesian. It installs for the current user in
`%LOCALAPPDATA%\Programs\Pangrupa` with app-local runtime DLLs, a Start menu
entry and an optional desktop shortcut. No Swift installation or PATH change is
needed on the target PC. Quit Pangrupa from the tray before updating. Remove it
from Windows Settings → Apps; project data stays outside the install directory.

The Start menu includes a link to `licenses`. The build collects notices from
`Package.resolved` checkouts, the Web license dialog inputs and Inno Setup.
Review `Packaging/windows/licenses` when updating dependencies: Swift, Foundation,
FoundationICU and libdispatch use tag `swift-6.4.4-RELEASE`; ICU uses `release-76-1`.
The BoringSSL license is identical at both revisions in the Swift Crypto and
NIO SSL `hash.txt` files. The folder also includes curl, zlib and the
[Microsoft Visual C++ runtime terms](https://visualstudio.microsoft.com/license-terms/vs2022-cruntime/).

## Windows: `Pangrupa-Local-<version>-windows-x64.zip`

For a local build, run `pwsh -File Packaging/windows/build-local.ps1`, then
open `Packaging/out/local/pangrupa.exe`. Choose **Quit** in the tray before
rebuilding. Add `-Zip` to the build command to produce a distribution archive instead.

For a downloaded archive, extract on local NTFS. Use `local/pangrupa.exe` directly or run
`./local/install-local.ps1` to create the CLI hard link and Start menu shortcut.
Back up any existing `Pangrupa.lnk` before installing. You may specify a private
shortcut folder with `-Programs`. A compatible Swift runtime must be on PATH;
`-Zip` alone does not include runtime DLLs. CI uses `-Installer -Zip` to verify
the same runtime payload in both packages and publishes only the installer.

## CLI compatibility

`pangrupa-cli` beside `pangrupa` is a symlink on Linux and macOS, or a hard
link after running the Windows ZIP shortcut script. It is not a separate product. With no arguments it
prints CLI usage and exits 2. Existing scripts can replace `pangrupa-cli` with
`pangrupa` without changing subcommands. The CLI and browser share a workspace;
see [local API](../docs/api-local.md) for storage and workspace selection.

From `Packaging/out/local/bin`, use the saved provider from a terminal:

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

## Test an extracted package

Use the Playwright dependencies from `Web` and installed Chrome (or omit
`PANGRUPA_BROWSER` after `npx playwright install chromium` in `Web`). Use
`Web/dist/local` from the same build to check the embedded bytes. The model
fixture and rollback commands below are Linux checks.

```sh
export PANGRUPA_TEST_BINARY=/absolute/path/to/local/bin/pangrupa
export PANGRUPA_BROWSER=chrome
node Packaging/check-local.mjs "$PANGRUPA_TEST_BINARY" Web/dist/local
node Packaging/check-models.mjs "$PANGRUPA_TEST_BINARY"
sh Packaging/visual-check.sh all  # also requires Web/dist/web; or choose local or web
```

The smoke test uses a fresh directory under `PANGRUPA_TEST_DIR` (default
`~/.cache/pangrupa-tests`), no real provider or running tray, and keeps
screenshots and command output files there for review.
The model check runs a loopback HTTP fixture and a disposable ACP agent,
including a failed first build that forces a repair with the same overrides.

For the Linux rollback drill, also install `dbus-daemon`,
`gnome-keyring-daemon` and `secret-tool` and supply two trusted, extracted packages:

```sh
node Packaging/linux/check-rollback.mjs /path/to/local /path/to/Pangrupa-0.1.0-linux-x86_64
```

This creates a disposable home and a private session bus, generates a legacy
project, imports a copy into Local, migrates a synthetic key with consent and
checks recovery via the legacy CLI with a process-only key. No live provider,
user journal or desktop keyring is needed. It tests the old snapshot, not a
reverse conversion of projects created in Local.
