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
    # CI may have just run npm ci for both production entry points.
    if [ "${PANGRUPA_REUSE_NODE_MODULES:-0}" != 1 ]; then npm ci; fi
    npm run build:local
    test -s dist/local/index.html
)
export PANGRUPA_LOCAL_ONLY=1
node Packaging/local-package.mjs
# Re-plan even when only the names of Vite's hashed chunks changed.
set -- --package-path .build/local-package --disable-automatic-resolution --disable-build-manifest-caching -c "$configuration" --product pangrupa-local
if [ "$(uname -s):$configuration" = Linux:release ]; then
    # A normal SwiftPM link records the builder's Swift runtime directory.
    set -- "$@" --static-swift-stdlib
fi
swift build "$@" || {
    status=$?
    # SwiftPM can segfault in libdispatch during pre-planning on Linux.
    if [ "$status" -ne 139 ] || [ "$(uname -s):$configuration" != Linux:debug ]; then
        exit "$status"
    fi
    echo 'Swift build exited with status 139 (SIGSEGV); retrying once.' >&2
    swift build "$@"
}
mkdir -p Packaging/out/local/bin
# Replace atomically: a running Local server may still be using the previous inode.
stage=$(mktemp Packaging/out/local/bin/.pangrupa.XXXXXX)
trap 'rm -f "$stage"' EXIT
bin=$(swift build --package-path .build/local-package --disable-automatic-resolution -c "$configuration" --show-bin-path)
cp "$bin/pangrupa-local" "$stage"
chmod 755 "$stage"
if [ "$(uname -s):$configuration" = Linux:release ]; then
    dynamic=$(LC_ALL=C readelf -d "$stage")
    if printf '%s\n' "$dynamic" | grep -Eq 'NEEDED.*lib(swift|Foundation|_Foundation|dispatch|BlocksRuntime)|\((RUNPATH|RPATH)\).*(\[|:)/'; then
        echo 'Local must not depend on the build host or a Swift installation.' >&2
        exit 1
    fi
fi
mv -f "$stage" Packaging/out/local/bin/pangrupa
ln -sfn pangrupa Packaging/out/local/bin/pangrupa-cli
# Keep the previous build-script path usable without shipping a second executable.
ln -sfn bin/pangrupa Packaging/out/local/pangrupa-local
swift build --package-path .build/local-package --disable-automatic-resolution -c "$configuration" --product pangrupa-bundle
case $(uname -s) in
    Linux)
        "$bin/pangrupa-bundle" icons --out Packaging/out/local-icons
        install -m 644 Packaging/out/local-icons/256.png Packaging/out/local/pangrupa.png
        install -m 755 Packaging/linux/install-local.sh Packaging/out/local/
        if [ "$configuration" = release ]; then
            # Whitelist the package payload, never stale files or development aliases.
            archive="Packaging/out/Pangrupa-Local-trial-linux-$(uname -m).tar.gz"
            stage=$(mktemp "$archive.XXXXXX")
            tar --numeric-owner --owner=0 --group=0 -czf "$stage" -C Packaging/out local/bin/pangrupa local/bin/pangrupa-cli \
                local/install-local.sh local/pangrupa.png
            chmod 644 "$stage"
            mv -f "$stage" "$archive"
            printf 'Built %s\n' "$archive"
        fi
        ;;
    Darwin)
        sh Packaging/macos/package-local.sh "$bin/pangrupa-bundle"
        ;;
esac
printf '%s\n' 'Built Packaging/out/local/bin/pangrupa'
