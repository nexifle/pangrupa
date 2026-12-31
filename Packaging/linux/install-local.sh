#!/bin/sh
# Run from the extracted package. Never replace a different installation.
set -eu
package=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
test -x "$package/bin/pangrupa"
test -s "$package/pangrupa.png"
apps=${XDG_DATA_HOME:-$HOME/.local/share}/applications
mkdir -p "$apps"
# Exec fields are not shell commands. Reject ambiguous quoting/metacharacters.
case $package in
  *[!a-zA-Z0-9_./\ -]*) echo 'Move the package to a simple path before creating the shortcut.' >&2; exit 2;;
esac
entry=$apps/com.nexifle.pangrupa.desktop
stage=$(mktemp "$apps/.pangrupa.XXXXXX")
trap 'rm -f "$stage"' EXIT
cat > "$stage" <<EOF
[Desktop Entry]
Type=Application
Name=Pangrupa
Comment=Open the local modeling workspace in your browser
Exec="$package/bin/pangrupa"
Terminal=false
Categories=Graphics;Engineering;
Icon=$package/pangrupa.png
EOF
chmod 755 "$stage"
if ! ln -T "$stage" "$entry" 2>/dev/null; then
  if [ -L "$entry" ] || [ ! -f "$entry" ] || ! cmp -s "$entry" "$stage"; then
    echo "Cannot create $entry. Back up any existing shortcut first." >&2
    exit 1
  fi
fi
printf 'Created %s\n' "$entry"
