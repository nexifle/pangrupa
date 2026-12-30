#!/bin/sh
# Build-time dependencies: Swift toolchain, native C++ compiler, Node and npm.
# The resulting executable needs neither Node nor a directory of web resources.
set -eu
cd "$(dirname "$0")/.."
configuration=${1:-release}
case "$configuration" in
    debug|release) ;;
    *) echo 'usage: Packaging/build-local.sh [debug|release]' >&2; exit 2 ;;
esac
(
    cd Web
    npm ci
    npm run build:local
    test -s dist/local/index.html
)
# Re-plan even when only the names of Vite's hashed chunks changed.
swift build --disable-build-manifest-caching -c "$configuration" --product pangrupa-local
mkdir -p Packaging/out/local/bin
# Replace atomically: a running Local server may still be using the previous inode.
stage=$(mktemp Packaging/out/local/bin/.pangrupa.XXXXXX)
trap 'rm -f "$stage"' EXIT
cp -p ".build/$configuration/pangrupa-local" "$stage"
mv -f "$stage" Packaging/out/local/bin/pangrupa
ln -sfn pangrupa Packaging/out/local/bin/pangrupa-cli
# Keep the previous build-script path usable without shipping a second executable.
ln -sfn bin/pangrupa Packaging/out/local/pangrupa-local
case $(uname -s) in
    Linux)
        swift build -c "$configuration" --product pangrupa-bundle
        ".build/$configuration/pangrupa-bundle" icons --out Packaging/out/local-icons
        cp Packaging/out/local-icons/256.png Packaging/out/local/pangrupa.png
        cp Packaging/linux/install-local.sh Packaging/out/local/
        ;;
    Darwin) cp Packaging/macos/install-local.sh Packaging/out/local/ ;;
esac
printf '%s\n' 'Built Packaging/out/local/bin/pangrupa'
