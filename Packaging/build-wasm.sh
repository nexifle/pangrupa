#!/usr/bin/env bash
# Build the two independent worker modules. No SwiftPM desktop dependencies or
# source rewriting. Requires the Swift 6.4.4 toolchain and Packaging/setup-wasm.sh.
set -eo pipefail
cd "$(dirname "$0")/.."
cache=${PANGRUPA_WASM_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/pangrupa-wasm}
work=$cache/build
out=Web/src/wasm/generated
mkdir -p "$work"/{tmp,modules,include,objects} "$out"
export TMPDIR=$work/tmp
version=swift-6.4.4-RELEASE_wasm
sdk=${PANGRUPA_WASI_SDK:-$cache/$version.artifactbundle/$version/wasm32-unknown-wasip1}
emsdk=${EMSDK:-$cache/emsdk}
if [[ ! -d $sdk/WASI.sdk || ! -f $emsdk/emsdk_env.sh ]]; then
    echo 'Missing WASI or Emscripten SDK. Run bash Packaging/setup-wasm.sh first.' >&2
    exit 1
fi
EMSDK_QUIET=1 source "$emsdk/emsdk_env.sh" >/dev/null
swiftc --version | grep -F 'Swift version 6.4.4' || exit 1
em++ --version | grep -F '7.0.5' || exit 1
set -u
# Serialize shared object/module cache updates and publish only complete builds.
exec 9>"$work/lock"
flock 9
root=Sources/CManifold
bridge=Packaging/Wasm
stamp() { sha256sum Packaging/build-wasm.sh "$@" | sha256sum; }
mapfile -d '' -t vendor < <(find "$root/manifold" -type f -print0 | sort -z)
kernel=$(stamp "$root"/include/*.h "$root"/bridge.cpp "$bridge"/kernel.cpp "${vendor[@]}")
if [[ ! -s $out/manifold.wasm || ! -s $out/manifold.mjs || $(cat "$out/.kernel" 2>/dev/null || :) != "$kernel" ]]; then
    export objects=$work/objects
    export flags="-O2 -std=c++17 -include istream -DMANIFOLD_PAR=-1 -fwasm-exceptions -I$root/include -I$root/manifold/include -I$root/manifold/src"
    sources=("$root"/manifold/src/*.cpp "$root"/bridge.cpp "$bridge"/kernel.cpp)
    compiled=()
    for file in "${sources[@]}"; do compiled+=("$objects/${file##*/}.o"); done
    printf '%s\0' "${sources[@]}" | xargs -0 -P4 -n1 bash -c 'em++ $flags -c "$0" -o "$objects/${0##*/}.o"'
    em++ "${compiled[@]}" -O2 -fwasm-exceptions --no-entry -sMODULARIZE -sEXPORT_ES6 -sENVIRONMENT=worker \
        -sALLOW_MEMORY_GROWTH -sMAXIMUM_MEMORY=268435456 -sSTACK_SIZE=2097152 \
        -sEXPORTED_FUNCTIONS=_malloc,_free -sEXPORTED_RUNTIME_METHODS=HEAPU8 -o "$work/manifold.mjs"
    for file in manifold.mjs manifold.wasm; do
        cp "$work/$file" "$out/.$file" && mv "$out/.$file" "$out/$file"
    done
    echo "$kernel" > "$out/.kernel"
fi
shared=(Sources/PangrupaServer/{CADModel,Failure,ModelFormat}.swift)
reactor=$(stamp "$root"/include/*.h "$bridge"/{adapter.c,Reactor.swift} Sources/{PangrupaGeometry,PangrupaScript}/*.swift "${shared[@]}")
if [[ ! -s $out/pangrupa.wasm || $(cat "$out/.swift" 2>/dev/null || :) != "$reactor" ]]; then
    cp "$root/include/pangrupa_manifold.h" "$work/include/"
    echo 'module CManifold { header "pangrupa_manifold.h" export * }' > "$work/include/module.modulemap"
    clang --target=wasm32-unknown-wasip1 --sysroot="$sdk/WASI.sdk" -O2 -I "$work/include" -c "$bridge/adapter.c" -o "$work/adapter.o"
    # Clang PCM files embed absolute SDK paths. A relocated SDK must not
    # share the old cache, even when the SDK version is unchanged.
    sdkKey=$(realpath "$sdk" | sha256sum | cut -d' ' -f1)
    common=(-target wasm32-unknown-wasip1 -sdk "$sdk/WASI.sdk" -static-stdlib -Osize -whole-module-optimization
        -resource-dir "$sdk/swift.xctoolchain/usr/lib/swift_static" -parse-as-library
        -module-cache-path "$work/modules/$sdkKey" -I "$work/include" -I "$work")
    for mod in PangrupaGeometry PangrupaScript; do
        swiftc "${common[@]}" -module-name "$mod" -emit-module -emit-module-path "$work/$mod.swiftmodule" \
            -c Sources/"$mod"/*.swift -o "$work/$mod.o"
    done
    swiftc "${common[@]}" -module-name PangrupaCAD -Xclang-linker "-resource-dir=$sdk/swift.xctoolchain/usr/lib/clang" \
        -Xclang-linker -mexec-model=reactor -Xlinker --strip-debug -Xlinker --max-memory=536870912 \
        -Xlinker -z -Xlinker stack-size=8388608 -Xlinker --export=input -Xlinker --export=execute \
        -Xlinker --export=output -Xlinker --export=releaseOutput \
        "${shared[@]}" "$bridge/Reactor.swift" "$work"/{PangrupaGeometry,PangrupaScript,adapter}.o -o "$work/pangrupa.wasm"
    cp "$work/pangrupa.wasm" "$out/.pangrupa.wasm" && mv "$out/.pangrupa.wasm" "$out/pangrupa.wasm"
    echo "$reactor" > "$out/.swift"
fi
wc -c "$out"/*.wasm
