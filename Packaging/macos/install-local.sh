#!/bin/sh
# Finder launcher with a distinct bundle identifier. The executable is a link
# to the test package so command-line and Finder launches use identical bytes.
set -eu
package=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
test -x "$package/bin/pangrupa"
app=$HOME/Applications/Pangrupa\ Local.app
mkdir -p "$app/Contents/MacOS"
ln -sfn "$package/bin/pangrupa" "$app/Contents/MacOS/pangrupa"
cat > "$app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.pangrupa.Local</string>
  <key>CFBundleName</key><string>Pangrupa Local</string>
  <key>CFBundleExecutable</key><string>pangrupa</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
printf 'Created %s\n' "$app"
