#!/usr/bin/env bash
# Pangrupa — assemble Pangrupa.app (macOS).
#
#   ./Packaging/macos/build-app.sh
#   SKIP_BUILD=1 ./Packaging/macos/build-app.sh      # reuse the release build
#
# Result: Packaging/out/Pangrupa.app
#
#   Pangrupa.app/Contents/MacOS/pangrupa        the desktop app
#   Pangrupa.app/Contents/MacOS/pangrupa-cli    the headless CLI
#   Pangrupa.app/Contents/Info.plist            from `pangrupa-bundle plist`
#   Pangrupa.app/Contents/Resources/AppIcon.icns  from `pangrupa-bundle icons`
#   Pangrupa.app/Contents/Resources/*.bundle      SwiftPM resources (prompts, fonts)
#
# The app is signed ad-hoc (`codesign --sign -`) when codesign is available, so
# it launches on the machine that built it without a Gatekeeper prompt for
# unsigned bundles. Distributing it to other people needs a Developer ID and
# notarisation; both are outside this script.
#
# Must be run on macOS: `iconutil` and `codesign` only exist there.

set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/../.." && pwd)
out="$repo/Packaging/out"
stage="$out/stage-macos"

say() { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
  sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 0
fi

if [ "$(uname -s)" != "Darwin" ]; then
  die "build-app.sh assembles a macOS app bundle — run it on macOS"
fi

version=$(sed -n 's/^ *public static let version = "\([0-9][^"]*\)".*/\1/p' \
  "$repo/Sources/PangrupaCLIKit/BundleAssets.swift" | head -n 1)
[ -n "$version" ] || die "could not read the version from Sources/PangrupaCLIKit/BundleAssets.swift"

say "Pangrupa $version — assembling Pangrupa.app"
mkdir -p "$out"

# --- 1. release binaries -----------------------------------------------------

if [ "${SKIP_BUILD:-0}" = "1" ]; then
  note "SKIP_BUILD=1 — reusing the existing release build"
else
  say "Building the release binaries (swift build -c release)"
  # One product per invocation: SwiftPM builds only one product when several
  # --product flags are given.
  for product in pangrupa pangrupa-cli pangrupa-bundle; do
    note "swift build -c release --product $product"
    ( cd "$repo" && swift build -c release --product "$product" )
  done
fi
bin=$(cd "$repo" && swift build -c release --show-bin-path)
for name in pangrupa pangrupa-cli pangrupa-bundle; do
  [ -x "$bin/$name" ] || die "missing $bin/$name — build the release binaries first"
done

# --- 2. the bundle -----------------------------------------------------------

app="$out/Pangrupa.app"
rm -rf "$app" "$stage"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

say "Copying the binaries"
install -m 0755 "$bin/pangrupa" "$app/Contents/MacOS/pangrupa"
install -m 0755 "$bin/pangrupa-cli" "$app/Contents/MacOS/pangrupa-cli"

# SwiftPM resource bundles (system prompts, the bundled Inter fonts with their
# OFL licence) go to Contents/Resources: `Bundle.main.resourceURL` is the first
# place the generated `Bundle.module` accessor looks.
say "Copying the resource bundles"
for bundle in "$bin"/*.bundle; do
  [ -d "$bundle" ] || continue
  cp -R "$bundle" "$app/Contents/Resources/"
done

say "Writing Info.plist (pangrupa-bundle plist)"
"$bin/pangrupa-bundle" plist --out "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"

say "Building AppIcon.icns (pangrupa-bundle icons + iconutil)"
iconset="$stage/AppIcon.iconset"
"$bin/pangrupa-bundle" icons --out "$iconset" --appiconset
if command -v iconutil > /dev/null 2>&1; then
  iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
  note "AppIcon.icns written"
else
  note "iconutil is missing — the app gets no icon (everything else still works)"
fi

# The licence and the product page travel with the app.
[ -f "$repo/LICENSE" ] && install -m 0644 "$repo/LICENSE" "$app/Contents/Resources/LICENSE.txt"
[ -f "$repo/README.md" ] && install -m 0644 "$repo/README.md" "$app/Contents/Resources/README.md"

# --- 3. ad-hoc signature -----------------------------------------------------

if command -v codesign > /dev/null 2>&1; then
  say "Signing the bundle ad-hoc (codesign --sign -)"
  codesign --force --deep --sign - "$app" > /dev/null 2>&1 \
    || note "codesign failed — the bundle is still runnable on this machine via right-click > Open"
  codesign --verify --deep --strict "$app" > /dev/null 2>&1 \
    && note "signature verified"
else
  note "codesign is missing — skipping the ad-hoc signature"
fi

say "Done"
note "$app"
note "run it with: open \"$app\"   (or double-click it in Finder)"
