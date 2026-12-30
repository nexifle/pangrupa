#!/bin/sh
# Run from the extracted Local test package. No system-wide installation.
set -eu
package=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
test -x "$package/bin/pangrupa"
apps=${XDG_DATA_HOME:-$HOME/.local/share}/applications
mkdir -p "$apps"
# Exec fields are not shell commands. Reject ambiguous quoting/metacharacters.
case $package in
  *[!a-zA-Z0-9_./\ -]*) echo 'Move the package to a simple path before creating the shortcut.' >&2; exit 2;;
esac
entry=$apps/com.nexifle.pangrupa.desktop
cat > "$entry" <<EOF
[Desktop Entry]
Type=Application
Name=Pangrupa
Comment=Open the local modeling workspace in your browser
Exec="$package/bin/pangrupa"
Terminal=false
Categories=Graphics;Engineering;
Icon=$package/pangrupa.png
EOF
chmod 755 "$entry"
legacy=$apps/dev.pangrupa.Local.desktop
if [ -f "$legacy" ] && grep -Fxq "Exec=\"$package/bin/pangrupa\"" "$legacy"; then
  rm -f "$legacy"
fi
printf 'Created %s\n' "$entry"
