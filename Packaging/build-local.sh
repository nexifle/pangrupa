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
mkdir -p Packaging/out/local
cp ".build/$configuration/pangrupa-local" Packaging/out/local/pangrupa-local
printf '%s\n' 'Built Packaging/out/local/pangrupa-local'
