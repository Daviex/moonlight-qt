#!/usr/bin/env bash
# Build the Steam Frame player against the same FFmpeg and libxml2 releases as app/lib.
set -euo pipefail

version=1.6.0
revision=688e67ac70683d683a18a448b663b5515ff461f7
if [[ $# == 1 && $1 == --version ]]; then
    printf '%s\n' "$version"
    exit 0
fi
if [[ $# != 2 ]]; then
    echo "Usage: $0 BUILD_DIRECTORY OUTPUT_EXECUTABLE" >&2
    exit 2
fi
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$1"
cache=$(cd "$1" && pwd -P)
# CMake records absolute source paths. Keep prior checkouts and their patched
# trees intact, and reuse only dependencies with independent cache checks.
work=$cache/$version
mkdir -p "$work"
output=$(realpath -m "$2")
src=$work/src
prefix=$cache/prefix
patches=("$root/packaging/steam-frame/"{player-handoff,depth,pyrowave-build,uplink-player,xr-core,xr-ui,xr-renderer,xr-shaders}.patch)
jobs=${BUILD_JOBS:-$(nproc)}
cd "$work"

if [[ ! -d $src/.git ]]; then
    git clone --quiet --depth 1 --branch "v$version" https://github.com/simplysanatori/moonlight-xr-steam-frame.git "$src"
fi
[[ $(git -C "$src" rev-parse HEAD) == "$revision" ]]
git -C "$src" submodule update --init --recursive --depth 1 third_party/OpenXR-SDK
# Compare complete Git trees, including the index. A successful reverse patch check
# alone would also accept unrelated source edits in a reused build directory.
if ! git -C "$src" diff --cached --quiet "$revision"; then
    echo "Unexpected staged changes in the player checkout: $src" >&2
    exit 1
fi
index_dir=$(mktemp -d "$work/patch-index.XXXXXXXX")
trap 'rm -f -- "$index_dir/index"; rmdir -- "$index_dir"' EXIT
expected_tree=$(
    export GIT_INDEX_FILE="$index_dir/index"
    git -C "$src" read-tree "$revision"
    git -C "$src" apply --cached "${patches[@]}"
    git -C "$src" write-tree
)
if ! git -C "$src" diff --quiet "$expected_tree"; then
    previous_tree=$(cat "$work/player-source-tree" 2>/dev/null || true)
    if git -C "$src" diff --quiet "$revision"; then
        git -C "$src" apply "${patches[@]}"
    elif [[ $previous_tree =~ ^[0-9a-f]{40}$ ]] && git -C "$src" diff --quiet "$previous_tree"; then
        git -C "$src" diff --binary "$previous_tree" "$expected_tree" | git -C "$src" apply
    else
        echo "Unexpected source changes in the player checkout: $src" >&2
        exit 1
    fi
fi
git -C "$src" diff --exit-code "$expected_tree"
printf '%s\n' "$expected_tree" > "$work/player-source-tree"

triplet=aarch64-linux-gnu
ffmpeg_cross=()
xml_cross=()
cmake_cross=()
if [[ $(uname -m) != aarch64 ]]; then
    ffmpeg_cross=(--enable-cross-compile --arch=aarch64 --target-os=linux --cross-prefix="$triplet-")
    xml_cross=(--host="$triplet")
    cmake_cross=(-DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64
                 -DCMAKE_C_COMPILER="$triplet-gcc" -DCMAKE_CXX_COMPILER="$triplet-g++")
    export PKG_CONFIG_LIBDIR="/usr/lib/$triplet/pkgconfig:/usr/share/pkgconfig"
fi

unpack() {
    local name=$1 url=$2 sha=$3
    if [[ ! -f $work/$name.tar.xz ]]; then
        curl --fail --location --silent --show-error --retry 3 "$url" -o "$work/$name.tar.xz.part"
        printf '%s  %s\n' "$sha" "$work/$name.tar.xz.part" | sha256sum --check
        mv "$work/$name.tar.xz.part" "$work/$name.tar.xz"
    fi
    printf '%s  %s\n' "$sha" "$work/$name.tar.xz" | sha256sum --check
    tar -xf "$work/$name.tar.xz" -C "$work"
}
# Link with the pinned development headers and sonames. The distributable keeps the
# corresponding runtime libraries and assets from the checksum-verified Frame release.
if [[ ! -e $prefix/lib/pkgconfig/libavcodec.pc ]]; then
    unpack ffmpeg-7.0.2 https://ffmpeg.org/releases/ffmpeg-7.0.2.tar.xz \
        8646515b638a3ad303e23af6a3587734447cb8fc0a0c064ecdb8e95c4fd8b389
    (
        cd ffmpeg-7.0.2
        ./configure --prefix="$prefix" "${ffmpeg_cross[@]}" --enable-shared --disable-static \
            --disable-programs --disable-doc --disable-debug --disable-autodetect --enable-pthreads \
            --disable-network --disable-avdevice --disable-avfilter --disable-swresample --disable-everything \
            --enable-decoder=h264,hevc --enable-parser=h264,hevc --enable-demuxer=mov,matroska,h264,hevc \
            --enable-bsf=h264_mp4toannexb,hevc_mp4toannexb --enable-protocol=file
        make -j"$jobs" && make install
    )
fi
if [[ ! -e $prefix/lib/pkgconfig/libxml-2.0.pc ]]; then
    unpack libxml2-2.13.9 https://download.gnome.org/sources/libxml2/2.13/libxml2-2.13.9.tar.xz \
        a2c9ae7b770da34860050c309f903221c67830c86e4a7e760692b803df95143a
    (
        cd libxml2-2.13.9
        ./configure --prefix="$prefix" "${xml_cross[@]}" --enable-shared --disable-static \
            --without-python --without-zlib --without-lzma --without-icu --without-readline \
            --without-history --without-http --without-ftp --without-debug
        make -j"$jobs" && make install
    )
fi

# Only cache the staged ARM64 library and headers, never CMake's absolute paths.
ncnn=$(realpath -m "$cache/ncnn")
builder=$src/depth/tools/build-ncnn.sh
build_id=$(cd "$src/depth/tools" && sha256sum build-ncnn.sh ncnn-low-priority.patch ncnn-fence-timeout.patch | sha256sum | cut -d' ' -f1)
if [[ ! -f $ncnn/dist/build-id || $(cat "$ncnn/dist/build-id") != "$build_id" ]] ||
   ! (cd "$ncnn/dist" && sha256sum --check --status SHA256SUMS); then
    MLXR_NCNN_ROOT="$ncnn" JOBS="${NCNN_JOBS:-3}" bash "$builder"
    (
        cd "$ncnn/dist"
        find include lib -type f -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS
        printf '%s\n' "$build_id" > build-id
    )
fi

bash "$root/scripts/build-steam-frame-pyrowave.sh" "$cache/pyrowave" "$(dirname "$output")/moonlight-pyrowave-probe"
# Private common-c source tree for the XR extension. Keep the desktop and
# PyroWave probe builds on the exact, unmodified submodule.
base="$root/moonlight-common-c/moonlight-common-c"
common="$work/common-$(git -C "$base" rev-parse HEAD)-$(sha256sum "$root/packaging/steam-frame/uplink-common.patch" | cut -d' ' -f1)"
if [[ ! -d $common ]]; then
    stage=$(mktemp -d "$work/common.XXXXXXXX")
    git -C "$base" archive HEAD | tar -x -C "$stage"
    (cd "$stage" && patch --batch --fuzz=0 -p1 < "$root/packaging/steam-frame/uplink-common.patch")
    mv -T "$stage" "$common"
fi
for sub in enet nanors; do
    if [[ ! -L $common/$sub ]]; then rmdir "$common/$sub"; fi
    ln -sfn "$base/$sub" "$common/$sub"
done
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig"
cmake -S "$src" -B "$work/obj" -G Ninja -DCMAKE_BUILD_TYPE=Release "${cmake_cross[@]}" \
    -DMLXR_SENTRY_DSN_FILE:FILEPATH= \
    -DMLXR_COMMON_C="$common" \
    -DMLXR_PYROWAVE_INCLUDE="$root/packaging/steam-frame" \
    -DMLXR_PYROWAVE_LIBRARY="$cache/pyrowave/libmlxr_pyrowave.a" \
    -DMLXR_BUNDLED_LIBS_DIR="$prefix" -DMLXR_NCNN_DIR="$ncnn/dist"
cmake --build "$work/obj" --parallel "$jobs" --target moonlight-xr test_m4_launcher test_m4_place test_m4_prefs test_depth test_controller test_presence test_ui_settings test_hud test_layout test_ui_panels test_m4_hud test_m4_cards test_ui_i18n \
    test_m4_cogrows test_m4_split test_m4_padtune test_m4_loweroffer test_m4_wristglance test_m4_motionaim \
    test_statsgraph test_macroedit test_pairlook test_passwin test_notice
# Upstream skips its entire depth path if the archive is absent. Verify the actual player before stripping.
"$triplet-nm" -C "$work/obj/moonlight-xr" | grep -F ' T ncnn::Net::Net()' >/dev/null
"$triplet-nm" "$work/obj/moonlight-xr" | grep -E ' [Tt] mlxr_pyrowave_decode$' >/dev/null
if [[ $(uname -m) == aarch64 ]]; then
    # The unmodified upstream player rejects --qt-handoff-v1 before it reaches --network.
    if "$work/obj/moonlight-xr" --qt-handoff-v1 --network bogus > "$work/argument-smoke.log" 2>&1; then exit 1; fi
    grep -Fq 'MLXR_ERROR: --network takes' "$work/argument-smoke.log"
    # GPU inference and sustained engine benchmarks need a Vulkan device.
    (cd "$work/obj" && ctest -R '^(ui_(settings|panels|i18n)|xrcore_(hud|layout|presence|controller|statsgraph|macroedit|pairlook|passwin|notice)|m4_(launcher|place|prefs|hud|cards|cogrows|split|padtune|loweroffer|wristglance|motionaim)|depth_(spec|arith|norm|motion|scale))$' \
        --no-tests=error --output-on-failure)
fi
mkdir -p "$(dirname "$output")"
install -m 755 "$work/obj/moonlight-xr" "$output"
"$triplet-strip" --strip-unneeded "$output"
patchelf --set-rpath '$ORIGIN/lib' "$output"
LC_ALL=C readelf -h "$output" | grep -Eq 'Machine: +AArch64'
