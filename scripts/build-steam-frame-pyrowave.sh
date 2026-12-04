#!/usr/bin/env bash
# Build the static player backend and its standalone diagnostic.
set -euo pipefail
native_test=false
if [[ ${1:-} == --native-test ]]; then
    native_test=true
    shift
fi
if [[ $# != 2 ]]; then
    echo "Usage: $0 [--native-test] BUILD_DIRECTORY OUTPUT_EXECUTABLE" >&2
    exit 2
fi
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$1"/{codec,probe}
build=$(cd "$1" && pwd)
jobs=${BUILD_JOBS:-$(nproc)}
qmake=(qmake6)
prefix=
if [[ $native_test == false && $(uname -m) != aarch64 ]]; then
    qmake=(aarch64-linux-gnu-qmake6 -spec linux-aarch64-gnu-g++)
    prefix=aarch64-linux-gnu-
fi
(
    cd "$build/codec"
    "${qmake[@]}" "$root/packaging/steam-frame/pyrowave-frame.pro"
    make -j"$jobs"
)
# Volk defines data symbols named like Vulkan functions. Visibility alone
# prevents interposition across DSOs but NOT within the player executable.
# Rewrite both definitions and references in the private archive, leaving
# the player's normal libvulkan entry points and loader strings untouched.
archive=$build/codec/libmlxr_pyrowave.a
"${prefix}nm" -g --defined-only "$archive" |
    awk '$3 ~ /^vk[A-Z]/ { print $3, "mlxr_private_" $3 }' > "$build/volk-symbols"
grep -q '^vkGetInstanceProcAddr ' "$build/volk-symbols"
"${prefix}objcopy" --redefine-syms="$build/volk-symbols" "$archive" "$build/libmlxr_pyrowave.a"
(
    cd "$build/probe"
    "${qmake[@]}" "$root/tests/steam-frame/pyrowave/probe.pro" CONFIG+=release
    make -j"$jobs"
)
bin=$build/probe/moonlight-pyrowave-probe
if [[ $native_test == false ]]; then
    LC_ALL=C readelf -h "$bin" | grep -Eq 'Machine: +AArch64'
fi
install -Dm755 -s --strip-program="${prefix}strip" "$bin" "$2"
