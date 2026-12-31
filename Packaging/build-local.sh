#!/bin/sh
# Build the browser workspace first: EmbedAssets enumerates its hashed filenames.
set -eu
cd "$(dirname "$0")/.."
configuration=${1:-release}
case "$configuration" in
    debug|release) ;;
    *) echo 'usage: Packaging/build-local.sh [debug|release]' >&2; exit 2 ;;
esac
out=Packaging/out
mkdir -p "$out"
# A concurrent build could replace dist/local between planning and embedding.
stage=$out/.building-local
mkdir "$stage" || { echo "Check for another build before removing $stage" >&2; exit 1; }
trap 'rm -rf "$stage"' EXIT
(
    cd Web
    if [ "${PANGRUPA_REUSE_NODE_MODULES:-0}" != 1 ]; then npm ci; fi
    npm run build:local
    test -s dist/local/index.html
)
set -- --disable-automatic-resolution --disable-build-manifest-caching -c "$configuration"
bin=$(swift build "$@" --show-bin-path)
if [ "$(uname -s):$configuration" = Linux:release ]; then
    set -- "$@" --static-swift-stdlib
fi
swift build "$@" --product pangrupa || {
    status=$?
    # SwiftPM can segfault in libdispatch during pre-planning on Linux.
    if [ "$status" -ne 139 ] || [ "$(uname -s):$configuration" != Linux:debug ]; then
        exit "$status"
    fi
    echo 'Swift build exited with status 139 (SIGSEGV); retrying once.' >&2
    swift build "$@" --product pangrupa
}
swift build "$@" --product pangrupa-bundle
helper=$bin/pangrupa-bundle
version=$("$helper" --version)
version=${version#pangrupa-bundle }
case $version in ''|*[!0-9.]*) echo 'Invalid package version' >&2; exit 1;; esac
app=$stage/local
mkdir -p "$app/bin"
install -m 755 "$bin/pangrupa" "$app/bin/pangrupa"
ln -s pangrupa "$app/bin/pangrupa-cli"
case $(uname -s) in
    Linux)
        "$helper" icons --out "$stage/icons"
        install -m 644 "$stage/icons/256.png" "$app/pangrupa.png"
        install -m 755 Packaging/linux/install-local.sh "$app/"
        if [ "$configuration" = release ]; then
            dynamic=$(LC_ALL=C readelf -d "$app/bin/pangrupa")
            if printf '%s\n' "$dynamic" | grep -Eq 'NEEDED.*lib(swift|Foundation|_Foundation|dispatch|BlocksRuntime|gtk|gdk|adwaita)|\((RUNPATH|RPATH)\).*(\[|:)/'; then
                echo 'Unexpected Swift, GUI or build-host runtime dependency.' >&2
                exit 1
            fi
            archive="$out/Pangrupa-Local-$version-linux-$(uname -m).tar.gz"
            tar --numeric-owner --owner=0 --group=0 -czf "$stage/package.tar.gz" -C "$stage" local
            mv -f "$stage/package.tar.gz" "$archive"
            printf 'Built %s\n' "$archive"
        fi
        ;;
    Darwin)
        if [ "$configuration" = release ]; then
            sh Packaging/macos/package-local.sh "$helper" "$app/bin/pangrupa" "$version"
        fi
        ;;
esac
# Replace the preview executable atomically, without touching a running server.
mkdir -p "$out/local/bin"
mv -f "$app/bin/pangrupa" "$out/local/bin/pangrupa"
ln -sfn pangrupa "$out/local/bin/pangrupa-cli"
legacy=$out/local/pangrupa-local
if [ -L "$legacy" ] && [ "$(readlink "$legacy")" = bin/pangrupa ]; then
    rm "$legacy"
fi
if [ "$(uname -s)" = Linux ]; then
    mv -f "$app/pangrupa.png" "$app/install-local.sh" "$out/local/"
fi
printf '%s\n' 'Built Packaging/out/local/bin/pangrupa'
