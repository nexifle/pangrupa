#!/bin/sh
# Called from the repository root by build-local.sh on macOS.
set -eu
test "$(uname -s)" = Darwin
out=Packaging/out
stage=$(mktemp -d "$out/.local-mac.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Pangrupa Local.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$out/local/bin/pangrupa" "$app/Contents/MacOS/pangrupa"
ln -s pangrupa "$app/Contents/MacOS/pangrupa-cli"
"$1" icons --out "$stage/AppIcon.iconset" --appiconset
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
plist="$app/Contents/Info.plist"
"$1" plist --out "$plist"
plutil -replace CFBundleIdentifier -string dev.pangrupa.Local "$plist"
plutil -replace CFBundleName -string 'Pangrupa Local' "$plist"
plutil -replace CFBundleDisplayName -string 'Pangrupa Local' "$plist"
plutil -insert LSUIElement -bool true "$plist"
plutil -lint "$plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
archive="$out/Pangrupa-Local-trial-macos-$(uname -m).zip"
ditto -c -k --keepParent "$app" "$stage/app.zip"
mv -f "$stage/app.zip" "$archive"
printf 'Built %s\n' "$archive"
