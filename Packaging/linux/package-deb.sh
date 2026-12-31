#!/bin/sh
# Package an extracted Linux release, not the mutable local preview.
set -eu
app=$(realpath "${1:?usage: package-deb.sh EXTRACTED_LOCAL_DIR}")
cd "$(dirname "$0")/../.."
version=$("$app/bin/pangrupa" --version | sed -n 's/^pangrupa //p')
printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'
arch=$(dpkg --print-architecture)
mkdir -p Packaging/out
stage=$(mktemp -d Packaging/out/.deb.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
root=$stage/package
id=com.nexifle.pangrupa
install -Dm755 "$app/bin/pangrupa" "$root/usr/bin/pangrupa"
strip --strip-debug "$root/usr/bin/pangrupa"
ln -s pangrupa "$root/usr/bin/pangrupa-cli"
install -Dm644 "$app/pangrupa.png" "$root/usr/share/icons/hicolor/256x256/apps/$id.png"
install -Dm644 LICENSE "$root/usr/share/doc/pangrupa/copyright"
install -m644 NOTICE "$root/usr/share/doc/pangrupa/NOTICE"
mkdir -p "$root/usr/share/applications" "$root/DEBIAN" "$stage/debian"
desktop=$root/usr/share/applications/$id.desktop
cat > "$desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Pangrupa
Comment=Open the local modeling workspace in your browser
Exec=/usr/bin/pangrupa
Terminal=false
Categories=Graphics;Engineering;
Icon=$id
EOF
desktop-file-validate "$desktop"
# Derive minimum runtime library versions from the actual ELF imports.
printf 'Source: pangrupa\n\nPackage: pangrupa\nArchitecture: any\n' > "$stage/debian/control"
libs=$(cd "$stage" && dpkg-shlibdeps -O package/usr/bin/pangrupa)
deps=${libs#shlibs:Depends=}
test -n "$deps" && test "$deps" != "$libs" || exit 1
cat > "$root/DEBIAN/control" <<EOF
Package: pangrupa
Version: $version
Architecture: $arch
Section: graphics
Priority: optional
Maintainer: Nexifle Labs <noreply@github.com>
Homepage: https://github.com/nexifle/pangrupa
Depends: $deps
Recommends: xdg-utils, libayatana-appindicator3-1
Description: Local 3D modeling workspace and command-line tools
EOF
dpkg-deb --root-owner-group -Zxz -z5 --build "$root" "$stage/package.deb"
mv "$stage/package.deb" "Packaging/out/pangrupa_${version}_${arch}.deb"
