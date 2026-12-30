#!/usr/bin/env bash
# Linux x86_64. Install only the two SDKs; the host Swift must match the Swift SDK.
set -euo pipefail
cache=${PANGRUPA_WASM_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/pangrupa-wasm}
mkdir -p "$cache/tmp"
cd "$cache"
export TMPDIR=$PWD/tmp
version=swift-6.4.4-RELEASE_wasm
if [[ ! -d $version.artifactbundle ]]; then
    curl -fsSL "https://download.swift.org/swift-6.4.4-release/wasm-sdk/swift-6.4.4-RELEASE/$version.artifactbundle.tar.gz" -o sdk.tar.gz
    echo '01e9c7af493f398d545050d5279901fff0fd9f3d0bd2fb345fd5ea862063a734  sdk.tar.gz' | sha256sum -c -
    tar xzf sdk.tar.gz
fi
if [[ ! -f emsdk/emsdk ]]; then
    curl -fsSL https://codeload.github.com/emscripten-core/emsdk/tar.gz/8a318c8b9a41a21936328f0fdff3498d46b7b518 -o emsdk.tar.gz
    echo 'cf8bfb3bb2cb1e587813a04e76ef5a268404501bd8e20a148e149448e1c356d0  emsdk.tar.gz' | sha256sum -c -
    mkdir -p emsdk
    tar xzf emsdk.tar.gz --strip-components=1 -C emsdk
fi
cd emsdk
./emsdk install 7.0.5
./emsdk activate 7.0.5
