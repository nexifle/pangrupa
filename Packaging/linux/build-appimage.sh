#!/usr/bin/env bash
# Pangrupa — build the Linux artifacts: an AppImage, a .deb and a .tar.gz.
#
#   ./Packaging/linux/build-appimage.sh
#   SKIP_BUILD=1 ./Packaging/linux/build-appimage.sh    # reuse Packaging/out/bin
#
# Everything lands in Packaging/out/:
#
#   Pangrupa-<version>-<arch>.AppImage         when appimagetool can be fetched
#   pangrupa_<version>_<debarch>.deb           when dpkg-deb is available
#   Pangrupa-<version>-linux-<arch>.tar.gz     always
#
# The binaries are copied out of `swift build -c release` and the Swift runtime
# libraries they link against are bundled next to them (`lib/pangrupa`), so a
# user needs nothing but a normal desktop with GTK 4 — no Swift toolchain, no
# terminal, no environment file. The launcher scripts written here set
# LD_LIBRARY_PATH themselves, which is why the artifacts are self-contained.
#
# Re-running the script is safe: every artifact is rebuilt from scratch.

set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/../.." && pwd)
out="$repo/Packaging/out"
stage="$out/stage"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/pangrupa-packaging"

say() { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
skip() { printf '==> skipped: %s\n' "$*"; }

usage() {
  sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
  usage
  exit 0
fi

# --- environment -------------------------------------------------------------

case "$(uname -s)" in
  Linux) ;;
  *) echo "This script builds the Linux artifacts; run it on Linux." >&2; exit 1 ;;
esac

machine=$(uname -m)
case "$machine" in
  x86_64 | amd64) arch="x86_64"; debarch="amd64"; appimage_arch="x86_64" ;;
  aarch64 | arm64) arch="aarch64"; debarch="arm64"; appimage_arch="aarch64" ;;
  *) echo "Unsupported machine: $machine" >&2; exit 1 ;;
esac

version=$(sed -n 's/^ *public static let version = "\([0-9][^"]*\)".*/\1/p' \
  "$repo/Sources/PangrupaCLIKit/BundleAssets.swift" | head -n 1)
if [ -z "$version" ]; then
  echo "Could not read the version from Sources/PangrupaCLIKit/BundleAssets.swift" >&2
  exit 1
fi

say "Pangrupa $version for Linux $arch"
mkdir -p "$out" "$cache"

# --- 1. release binaries -----------------------------------------------------

if [ "${SKIP_BUILD:-0}" = "1" ]; then
  note "SKIP_BUILD=1 — reusing the existing release build"
else
  say "Building the release binaries (swift build -c release)"
  # One product per invocation: SwiftPM builds only one product when several
  # --product flags are given, so a single call would silently skip two of them.
  for product in pangrupa pangrupa-cli pangrupa-bundle; do
    note "swift build -c release --product $product"
    ( cd "$repo" && swift build -c release --product "$product" )
  done
fi

bin=$(cd "$repo" && swift build -c release --show-bin-path)
for name in pangrupa pangrupa-cli pangrupa-bundle; do
  if [ ! -x "$bin/$name" ]; then
    echo "Missing $bin/$name — build the release binaries first." >&2
    exit 1
  fi
done

# --- 2. icons and desktop entries via pangrupa-bundle -----------------------

icons="$stage/icons"
rm -rf "$stage"
mkdir -p "$icons" "$stage/desktop"
say "Generating the icon set and bundle metadata (pangrupa-bundle)"
"$bin/pangrupa-bundle" icons --out "$icons"
"$bin/pangrupa-bundle" desktop --out "$stage/desktop/pangrupa.desktop" \
  --exec "/opt/pangrupa/bin/pangrupa" --icon "pangrupa"
"$bin/pangrupa-bundle" desktop --out "$stage/desktop/pangrupa-relocatable.desktop" \
  --exec "pangrupa" --icon "pangrupa"

# --- 3. the Swift runtime the binaries link against --------------------------

runtime_dir() {
  # Ask the compiler driver: it reports the toolchain's own runtime directory
  # even when `swift` is a shim (swiftly, xcrun, …) rather than the real binary.
  local dir
  dir=$(swift -print-target-info 2> /dev/null | tr -d '\n' \
    | sed -n 's/.*"runtimeLibraryPaths": *\[ *"\([^"]*\)".*/\1/p')
  if [ -n "$dir" ] && [ -d "$dir" ]; then
    echo "$dir"
    return 0
  fi
  # Fallback: .../toolchains/<version>/usr/bin/swift -> .../usr/lib/swift/linux
  local swift_real
  swift_real=$(readlink -f "$(command -v swift)")
  echo "$(dirname "$swift_real")/../lib/swift/linux"
}

# SwiftPM resource bundles (the model prompts in Pangrupa_PangrupaCore.bundle, the
# fonts and their OFL licence in Pangrupa_PangrupaDesign.bundle) have to sit next
# to the real binary: the generated `Bundle.module` accessor looks in the
# executable's own folder and aborts the process when the bundle is missing.
copy_resource_bundles() {
  local dest="$1" bundle
  for bundle in "$bin"/*.bundle; do
    [ -d "$bundle" ] || continue
    rm -rf "${dest:?}/$(basename "$bundle")"
    cp -R "$bundle" "$dest/"
  done
}

copy_runtime() {
  local dest="$1" source
  source=$(runtime_dir)
  if [ ! -d "$source" ]; then
    echo "Could not find the Swift runtime libraries next to $(command -v swift)" >&2
    echo "  (looked in $source — is the Swift toolchain installed?)" >&2
    exit 1
  fi
  mkdir -p "$dest"
  local name
  for name in \
    libswiftCore.so libswiftRuntime.so libswift_Concurrency.so libswift_StringProcessing.so \
    libswift_RegexParser.so libswiftGlibc.so libswiftDispatch.so libswiftObservation.so \
    libswiftSynchronization.so libswift_Builtin_float.so libswiftSwiftOnoneSupport.so \
    libdispatch.so libBlocksRuntime.so lib_InternalSwiftStaticMirror.so \
    libFoundation.so libFoundationEssentials.so libFoundationInternationalization.so \
    libFoundationNetworking.so libFoundationXML.so lib_FoundationICU.so; do
    if [ -e "$source/$name" ]; then
      cp -L "$source/$name" "$dest/$name"
    fi
  done
}

# The launcher every layout shares: it finds `lib/pangrupa` next to its own
# `bin/` directory and runs the real binary with the bundled runtime.
write_launcher() {
  local dest="$1" target="$2"
  mkdir -p "$(dirname "$dest")"
  cat > "$dest" <<EOF
#!/bin/sh
# Pangrupa launcher — runs the real binary with the bundled Swift runtime.
here=\$(dirname "\$(readlink -f "\$0")")
lib="\$here/../lib/pangrupa"
if [ -d "\$lib" ]; then
  LD_LIBRARY_PATH="\$lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
  export LD_LIBRARY_PATH
fi
exec "\$here/../lib/pangrupa/$target" "\$@"
EOF
  chmod 0755 "$dest"
}

# Install layout shared by the tarball, the .deb and the AppDir:
#   bin/pangrupa        launcher
#   bin/pangrupa-cli    launcher
#   lib/pangrupa/       the two binaries + the Swift runtime
#   share/applications/pangrupa.desktop
#   share/icons/hicolor/<size>/apps/pangrupa.png
install_tree() {
  local root="$1" desktop_source="$2"
  mkdir -p "$root/bin" "$root/lib/pangrupa" "$root/share/applications"
  install -m 0755 "$bin/pangrupa" "$root/lib/pangrupa/pangrupa"
  install -m 0755 "$bin/pangrupa-cli" "$root/lib/pangrupa/pangrupa-cli"
  copy_runtime "$root/lib/pangrupa"
  copy_resource_bundles "$root/lib/pangrupa"
  write_launcher "$root/bin/pangrupa" pangrupa
  write_launcher "$root/bin/pangrupa-cli" pangrupa-cli
  install -m 0644 "$desktop_source" "$root/share/applications/pangrupa.desktop"
  local size
  for size in 16 32 48 64 128 256 512; do
    mkdir -p "$root/share/icons/hicolor/${size}x${size}/apps"
    install -m 0644 "$icons/$size.png" "$root/share/icons/hicolor/${size}x${size}/apps/pangrupa.png"
  done
}

# --- 4. the AppDir (shared by the tarball's AppImage and plain installs) -----

say "Assembling the AppDir"
appdir="$out/Pangrupa.AppDir"
rm -rf "$appdir"
mkdir -p "$appdir"
install_tree "$appdir/usr" "$stage/desktop/pangrupa-relocatable.desktop"
# AppDir extras: the icon at the root, .DirIcon and the desktop file.
install -m 0644 "$icons/256.png" "$appdir/pangrupa.png"
ln -sf pangrupa.png "$appdir/.DirIcon"
install -m 0644 "$stage/desktop/pangrupa-relocatable.desktop" "$appdir/pangrupa.desktop"
cat > "$appdir/AppRun" <<'EOF'
#!/bin/sh
# Pangrupa AppRun — the AppImage loads this script and runs the app.
here=$(dirname "$(readlink -f "$0")")
PATH="$here/usr/bin:$PATH"
export PATH
exec "$here/usr/bin/pangrupa" "$@"
EOF
chmod 0755 "$appdir/AppRun"

# --- 5. the tarball (always built) ------------------------------------------

tarball="$out/Pangrupa-$version-linux-$arch.tar.gz"
say "Packing $tarball"
tar_root="$stage/Pangrupa-$version-linux-$arch"
rm -rf "$tar_root"
install_tree "$tar_root" "$stage/desktop/pangrupa-relocatable.desktop"
cp "$here/install-desktop-entry.sh" "$tar_root/install-desktop-entry.sh"
chmod 0755 "$tar_root/install-desktop-entry.sh"
cat > "$tar_root/README.txt" <<EOF
Pangrupa $version for Linux $arch
=================================

Run the app:            bin/pangrupa              (or double-click bin/pangrupa in a file manager)
Use the headless CLI:   bin/pangrupa-cli --help
Add it to the menu:     ./install-desktop-entry.sh

Everything (the Swift runtime included) is inside this folder; nothing else
needs to be installed. The desktop app needs GTK 4 (libgtk-4-1), which GNOME
42+ and other modern desktops already have.

Your settings and parts live in ~/.config/pangrupa (settings.json, data/).
Add an API key in Settings on first run — no environment file is used.
EOF
( cd "$stage" && tar -czf "$tarball" "Pangrupa-$version-linux-$arch" )
note "$(du -h "$tarball" | cut -f1)  $tarball"

# --- 6. the .deb (when dpkg-deb is available) -------------------------------

deb="$out/pangrupa_${version}_${debarch}.deb"
if command -v dpkg-deb > /dev/null 2>&1; then
  say "Building $deb"
  deb_root="$stage/deb"
  rm -rf "$deb_root"
  install_tree "$deb_root/opt/pangrupa" "$stage/desktop/pangrupa.desktop"
  # The desktop entry in /usr/bin and the icon theme, as Debian expects.
  mkdir -p "$deb_root/usr/bin" "$deb_root/usr/share/applications" "$deb_root/usr/share/icons/hicolor"
  ln -sf /opt/pangrupa/bin/pangrupa "$deb_root/usr/bin/pangrupa"
  ln -sf /opt/pangrupa/bin/pangrupa-cli "$deb_root/usr/bin/pangrupa-cli"
  install -m 0644 "$stage/desktop/pangrupa.desktop" "$deb_root/usr/share/applications/pangrupa.desktop"
  cp -r "$deb_root/opt/pangrupa/share/icons/hicolor/." "$deb_root/usr/share/icons/hicolor/"
  rm -rf "$deb_root/opt/pangrupa/share/icons"

  installed_kb=$(du -sk "$deb_root" | cut -f 1)
  mkdir -p "$deb_root/DEBIAN"
  cat > "$deb_root/DEBIAN/control" <<EOF
Package: pangrupa
Version: $version
Section: graphics
Priority: optional
Architecture: $debarch
Depends: libgtk-4-1, libgl1, libcurl4 | libcurl4t64, libxml2
Installed-Size: $installed_kb
Maintainer: Pangrupa contributors <pangrupa@localhost>
Description: Conversational parametric 3D modeling on your desktop
 Pangrupa turns a plain-language description into a parametric 3D part and
 exports it as STL, 3MF, STEP, GLB and a readable modelling script. The modelling
 engine runs on your machine; the only network traffic is the model provider
 you configure in the app's Settings screen.
EOF
  cat > "$deb_root/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database > /dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache > /dev/null 2>&1; then
  gtk-update-icon-cache -q -t /usr/share/icons/hicolor || true
fi
exit 0
EOF
  chmod 0755 "$deb_root/DEBIAN/postinst"
  dpkg-deb --root-owner-group -Zxz --build "$deb_root" "$deb" > /dev/null
  note "$(du -h "$deb" | cut -f1)  $deb"
else
  skip "dpkg-deb is not installed, so no .deb was built (install dpkg or use the tarball)"
fi

# --- 7. the AppImage (when appimagetool is available) -----------------------

appimage="$out/Pangrupa-$version-$arch.AppImage"
tool="$cache/appimagetool-$appimage_arch.AppImage"
if [ ! -x "$tool" ]; then
  say "Fetching appimagetool into $cache"
  mkdir -p "$cache"
  url="https://github.com/AppImage/AppImageKit/releases/download/continuous/appimagetool-$appimage_arch.AppImage"
  if curl -fsSL --retry 2 --connect-timeout 15 -o "$tool.part" "$url" 2> /dev/null \
    && mv "$tool.part" "$tool" && chmod 0755 "$tool"; then
    note "downloaded $(du -h "$tool" | cut -f 1)"
  else
    rm -f "$tool.part"
    skip "appimagetool could not be downloaded (no network?) — the .tar.gz and .deb are ready instead"
    note "to build the AppImage later, download $url into $cache and re-run this script"
  fi
fi

if [ -x "$tool" ]; then
  say "Building $appimage"
  if ARCH="$appimage_arch" "$tool" --no-appstream "$appdir" "$appimage" > /dev/null 2>&1 \
    || ARCH="$appimage_arch" "$tool" --appimage-extract-and-run --no-appstream "$appdir" "$appimage" > /dev/null 2>&1; then
    chmod 0755 "$appimage"
    note "$(du -h "$appimage" | cut -f1)  $appimage"
  else
    skip "appimagetool failed (it needs libfuse2 or --appimage-extract-and-run) — the .tar.gz and .deb are ready instead"
  fi
fi

# --- 8. summary --------------------------------------------------------------

say "Done — artifacts in $out"
for file in "$out"/*.AppImage "$out"/*.deb "$out"/*.tar.gz; do
  [ -e "$file" ] || continue
  printf '    %-44s %s\n' "$(basename "$file")" "$(du -h "$file" | cut -f 1)"
done
