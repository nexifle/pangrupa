#!/usr/bin/env bash
# Pangrupa — put Pangrupa in the application menu of the current user.
#
#   ./Packaging/linux/install-desktop-entry.sh
#   ./Packaging/linux/install-desktop-entry.sh --exec /path/to/pangrupa --icons /path/to/icons
#
# Writes, for the user only (no root needed, nothing outside $HOME):
#   ~/.local/share/applications/pangrupa.desktop
#   ~/.local/share/icons/hicolor/<size>x<size>/apps/pangrupa.png
# and refreshes the desktop and icon caches when the tools for it exist.
#
# It works from three places: inside the release tarball (bin/ + share/ next to
# this script), inside the repository (uses Packaging/out/icons when they have
# been generated, otherwise asks pangrupa-bundle for them), and on a machine
# where Pangrupa is installed in /opt/pangrupa.
#
# The desktop entry text is produced by `pangrupa-bundle desktop` when that tool
# is available (it is the canonical generator); the small fallback below exists
# so the tarball can install itself without shipping the build tool.

set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/../.." 2> /dev/null && pwd || true)
data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
apps_dir="$data_home/applications"
icons_dir="$data_home/icons/hicolor"

say() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

exec_path=""
icons_source=""
while [ $# -gt 0 ]; do
  case "$1" in
    --exec) exec_path="${2:-}"; shift 2 ;;
    --icons) icons_source="${2:-}"; shift 2 ;;
    -h | --help) sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument $1 (try --help)" ;;
  esac
done

# --- where is the app? -------------------------------------------------------

if [ -z "$exec_path" ]; then
  for candidate in \
    "$here/bin/pangrupa" \
    "/opt/pangrupa/bin/pangrupa" \
    "$repo/.build/release/pangrupa" \
    "$repo/.build/debug/pangrupa"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
      exec_path=$(readlink -f "$candidate")
      break
    fi
  done
fi
if [ -z "$exec_path" ]; then
  exec_path=$(command -v pangrupa || true)
fi
[ -n "$exec_path" ] && [ -x "$exec_path" ] \
  || die "could not find the pangrupa executable — pass --exec /path/to/pangrupa"
say "app:   $exec_path"

# --- where are the icons? ----------------------------------------------------

# A directory that holds either 16.png … 512.png or hicolor/<size>x<size>/apps/pangrupa.png.
find_icons() {
  local dir
  for dir in \
    "$icons_source" \
    "$here/icons" \
    "$repo/Packaging/out/stage/icons" \
    "$repo/Packaging/out/icons" \
    "$here/share/icons/hicolor" \
    "/opt/pangrupa/share/icons/hicolor"; do
    [ -n "$dir" ] || continue
    if [ -f "$dir/256.png" ] || [ -f "$dir/256x256/apps/pangrupa.png" ]; then
      echo "$dir"
      return 0
    fi
  done
  return 1
}

# Generates 16.png … 512.png into a cache directory using pangrupa-bundle.
generate_icons() {
  local bundle="" candidate
  for candidate in \
    "$here/bin/pangrupa-bundle" \
    "/opt/pangrupa/bin/pangrupa-bundle" \
    "$repo/.build/release/pangrupa-bundle" \
    "$repo/.build/debug/pangrupa-bundle"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then bundle="$candidate"; break; fi
  done
  [ -n "$bundle" ] || return 1
  local dest="${XDG_CACHE_HOME:-$HOME/.cache}/pangrupa-packaging/icons"
  mkdir -p "$dest"
  "$bundle" icons --out "$dest" > /dev/null
  echo "$dest"
}

icon_dir=""
if icon_dir=$(find_icons); then
  :
else
  icon_dir=$(generate_icons || true)
fi
[ -n "$icon_dir" ] || die "no icons found — run pangrupa-bundle icons --out DIR and pass --icons DIR"

# --- install the icons -------------------------------------------------------

say "icons: $icon_dir"
mkdir -p "$icons_dir"
installed=0
for size in 16 32 48 64 128 256 512; do
  source_png=""
  for candidate in "$icon_dir/$size.png" "$icon_dir/${size}x${size}/apps/pangrupa.png"; do
    if [ -f "$candidate" ]; then
      source_png="$candidate"
      break
    fi
  done
  [ -n "$source_png" ] || continue
  mkdir -p "$icons_dir/${size}x${size}/apps"
  install -m 0644 "$source_png" "$icons_dir/${size}x${size}/apps/pangrupa.png"
  installed=$((installed + 1))
done
[ "$installed" -gt 0 ] || die "no icon files were found in $icon_dir"

# The icon the entry points at: the 256 px file we just installed.
entry_icon="$icons_dir/256x256/apps/pangrupa.png"
[ -f "$entry_icon" ] || entry_icon="$icons_dir/128x128/apps/pangrupa.png"

# --- write the desktop entry -------------------------------------------------

mkdir -p "$apps_dir"
entry="$apps_dir/pangrupa.desktop"
bundle_tool=""
for candidate in "$here/bin/pangrupa-bundle" "$repo/.build/release/pangrupa-bundle" \
  "$repo/.build/debug/pangrupa-bundle" "/opt/pangrupa/bin/pangrupa-bundle"; do
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then
    bundle_tool="$candidate"
    break
  fi
done

if [ -n "$bundle_tool" ] \
  && "$bundle_tool" desktop --out "$entry" --exec "$exec_path" --icon "$entry_icon" > /dev/null 2>&1; then
  say "entry: $entry (written by pangrupa-bundle)"
else
  # Fallback: the same entry pangrupa-bundle writes, with absolute paths.
  escaped_exec=$(printf '%s' "$exec_path" | sed 's/\\/\\\\/g; s/"/\\"/g')
  cat > "$entry" <<EOF
[Desktop Entry]
Type=Application
Version=1.0
Name=Pangrupa
GenericName=Parametric 3D Modeling
Comment=Conversational parametric 3D modeling on your desktop
Exec="$escaped_exec"
Icon=$entry_icon
Terminal=false
Categories=Graphics;3DGraphics;Engineering;
Keywords=CAD;3D;STL;STEP;mesh;model;3D printing;
StartupNotify=true
StartupWMClass=Pangrupa
SingleMainWindow=true
X-GNOME-UsesNotifications=false
EOF
  say "entry: $entry"
fi
chmod 0644 "$entry"

# --- refresh the caches (best effort) ----------------------------------------

if command -v update-desktop-database > /dev/null 2>&1; then
  update-desktop-database -q "$apps_dir" || true
fi
if command -v gtk-update-icon-cache > /dev/null 2>&1; then
  gtk-update-icon-cache -q -t "$icons_dir" || true
fi

say "Pangrupa is now in your application menu."
