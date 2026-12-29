#!/usr/bin/env bash
# Pangrupa — build Pangrupa-<version>.dmg (macOS).
#
#   ./Packaging/macos/build-dmg.sh
#   SKIP_APP=1 ./Packaging/macos/build-dmg.sh    # reuse an existing Pangrupa.app
#
# Result: Packaging/out/Pangrupa-<version>.dmg — a disk image holding
# Pangrupa.app and an Applications alias, so the user drags the app into
# Applications and double-clicks it. No terminal, no environment file.
#
# Needs macOS (`hdiutil`). Calls build-app.sh first unless SKIP_APP=1.

set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/../.." && pwd)
out="$repo/Packaging/out"
stage="$out/stage-dmg"

say() { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
  sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 0
fi

[ "$(uname -s)" = "Darwin" ] || die "build-dmg.sh needs macOS (hdiutil)"
command -v hdiutil > /dev/null 2>&1 || die "hdiutil is missing — this is not a macOS system"

version=$(sed -n 's/^ *public static let version = "\([0-9][^"]*\)".*/\1/p' \
  "$repo/Sources/PangrupaCLIKit/BundleAssets.swift" | head -n 1)
[ -n "$version" ] || die "could not read the version from Sources/PangrupaCLIKit/BundleAssets.swift"

app="$out/Pangrupa.app"
if [ "${SKIP_APP:-0}" = "1" ]; then
  note "SKIP_APP=1 — reusing $app"
  [ -d "$app" ] || die "no $app — run build-app.sh first"
else
  "$here/build-app.sh"
fi

dmg="$out/Pangrupa-$version.dmg"
rm -rf "$stage" "$dmg"
mkdir -p "$stage"
say "Staging the disk image contents"
cp -R "$app" "$stage/Pangrupa.app"
ln -s /Applications "$stage/Applications"

# A short read-me on the image itself: the only instruction the user needs.
cat > "$stage/Read Me.txt" <<EOF
Pangrupa $version
=================

Drag Pangrupa into Applications, then open it from Launchpad or Applications.

On first launch, open Settings (the gear in the top bar) and add your model
provider and API key. Pangrupa keeps everything in
~/Library/Application Support/Pangrupa — settings.json, your parts and the
built models. No environment file is involved.

The command line tool is inside the app bundle:
  /Applications/Pangrupa.app/Contents/MacOS/pangrupa-cli --help
EOF

say "Creating $dmg (hdiutil)"
if hdiutil create -volname "Pangrupa $version" -srcfolder "$stage" -ov -format UDZO \
  -fs HFS+ "$dmg" > /dev/null; then
  note "$(du -h "$dmg" | cut -f 1)  $dmg"
else
  die "hdiutil could not create the disk image"
fi

say "Done"
note "open \"$dmg\" and drag Pangrupa to Applications"
