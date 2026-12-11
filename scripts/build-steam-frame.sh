#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
commit=$(git rev-parse HEAD)
export CI_VERSION=${CI_VERSION:-$(cat app/version.txt)-steam-frame-${commit:0:8}}
[[ $CI_VERSION =~ ^[a-zA-Z0-9._+-]+$ ]]
build_dir=${STEAM_FRAME_BUILD_DIR:-$root/build/steam-frame}
mkdir -p "$build_dir"
build_dir=$(realpath "$build_dir")

# Keep the release's Vulkan assets, codecs and matching Qt 6.8 plugins together.
# Build the launcher and the player that handles Moonlight's selected numeric app ID.
player_version=$(bash scripts/build-steam-frame-player.sh --version)
archive=moonlight-xr-steam-frame-$player_version-linux-arm64.tar.gz
player_url=https://github.com/simplysanatori/moonlight-xr-steam-frame/releases/download/v$player_version/$archive
digest=14bbfb902d8897309edb37d783e481d7b98a98e17f7b2623c7848d862c50a17f
scratch=$(mktemp -d "$build_dir/package.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
fetch_verified() {
    local name=$1 url=$2 sha256=$3
    if [[ -f $build_dir/$name ]]; then
        printf '%s  %s\n' "$sha256" "$build_dir/$name" | sha256sum --check
    else
        curl --fail --location --silent --show-error --retry 3 "$url" -o "$scratch/$name"
        printf '%s  %s\n' "$sha256" "$scratch/$name" | sha256sum --check
        mv "$scratch/$name" "$build_dir/$name"
    fi
}
fetch_verified "$archive" "$player_url" "$digest"
runtime=runtime-aarch64
runtime_url=https://github.com/AppImage/type2-runtime/releases/download/20251108/$runtime
runtime_sha256=00cbdfcf917cc6c0ff6d3347d59e0ca1f7f45a6df1a428a0d6d8a78664d87444
fetch_verified "$runtime" "$runtime_url" "$runtime_sha256"

# qmake keeps child Makefiles and does not invalidate objects when the version
# and source revision passed on the command line change between builds.
objects=$build_dir/obj/$commit/$CI_VERSION
mkdir -p "$objects"
if [[ $(uname -m) == aarch64 ]]; then
    qmake=(qmake6)
    strip=aarch64-linux-gnu-strip
else
    # Debian multiarch supplies the ARM Qt module metadata and native moc/rcc.
    host_tools=/usr/lib/qt6/libexec
    qmake=(aarch64-linux-gnu-qmake6 -spec linux-aarch64-gnu-g++
        "QT_TOOL.moc.binary=$host_tools/moc" "QT_TOOL.rcc.binary=$host_tools/rcc"
        "QT_TOOL.uic.binary=$host_tools/uic")
    strip=aarch64-linux-gnu-strip
fi
(
    cd "$objects"
    "${qmake[@]}" "$root/moonlight-qt.pro" CONFIG+=release CONFIG+=steam-frame-xr \
        CONFIG+=disable-ffmpeg CONFIG+=disable-kwin-scanout-guard DEFINES+=HAVE_STEAM_FRAME_DEPTH \
        DEFINES+=HAVE_STEAM_FRAME_PYROWAVE "MOONLIGHT_PACKAGE_SOURCE=$commit"
    make -j"${BUILD_JOBS:-$(nproc)}" release
)

bundle=$scratch/Moonlight-Steam-Frame
mkdir -p "$bundle/app"
tar -xzf "$build_dir/$archive" -C "$scratch" MoonlightXRNative/app MoonlightXRNative/CREDITS.md MoonlightXRNative/LICENSE.txt
upstream=$scratch/MoonlightXRNative
[[ $(cat "$upstream/app/VERSION") == "$player_version" ]]
for item in assets lib plugins qml qt.conf VERSION bug-report.sh docs mlxr-frame-tools; do
    mv "$upstream/app/$item" "$bundle/app/"
done
bash scripts/build-steam-frame-player.sh "$build_dir/player-build" "$bundle/app/moonlight-xr"
player_src=$build_dir/player-build/$player_version/src
# Our launcher uses the standalone converter and caches each pair on the Frame.
# The upstream flat launcher's other Steam integration tools are not needed.
install -m 644 "$player_src/tools/frame-models/frame-controller-models.py" "$bundle/app/"
install -m 755 packaging/steam-frame/prepare-frame-models.sh "$bundle/app/"
if compgen -G "$bundle/app/assets/models/frame_controller_*" >/dev/null; then
    echo "Unexpected device-specific controller models in the bundle" >&2
    exit 1
fi
for model in zipdepth_256_int8dr zipdepth_512x288_fp16 midas_v21_small_256_fp16; do
    test -s "$bundle/app/assets/depth/$model.tflite"
done
install -m 755 "$objects/app/moonlight" "$bundle/app/moonlight"
"$strip" --strip-unneeded "$bundle/app/moonlight"
patchelf --set-rpath '$ORIGIN/lib' "$bundle/app/moonlight"
for binary in moonlight moonlight-xr mlxr-frame-tools; do
    test -x "$bundle/app/$binary"
    LC_ALL=C readelf -h "$bundle/app/$binary" | grep -Eq 'Machine: +AArch64'
done
test "$(patchelf --print-rpath "$bundle/app/moonlight")" = '$ORIGIN/lib'
LC_ALL=C grep -aFq "Moonlight package source: $commit" "$bundle/app/moonlight" || {
    echo "The launcher was not built from $commit" >&2
    exit 1
}
install -m 755 packaging/steam-frame/launch.sh "$bundle/launch.sh"
cp LICENSE "$bundle/LICENSE-moonlight-qt"
cp "$upstream/LICENSE.txt" "$bundle/LICENSE-moonlight-xr"
cp "$upstream/CREDITS.md" "$bundle/CREDITS-moonlight-xr.md"
printf 'launcher_commit=%s\nlauncher_version=%s\nplayer_assets_url=%s\nplayer_assets_sha256=%s\n' \
    "$commit" "$CI_VERSION" "$player_url" "$digest" > "$bundle/SOURCES"
printf 'player_commit=%s\nplayer_patch_sha256=%s\n' \
    "$(git -C "$player_src" rev-parse HEAD)" \
    "$(sha256sum packaging/steam-frame/player-handoff.patch | cut -d' ' -f1)" >> "$bundle/SOURCES"
printf 'depth_patch_sha256=%s\nlitert_version=2.21.0\n' \
    "$(sha256sum packaging/steam-frame/depth.patch | cut -d' ' -f1)" >> "$bundle/SOURCES"
printf 'controller_patch_sha256=%s\ncontroller_converter_sha256=%s\n' \
    "$(sha256sum packaging/steam-frame/controller-models.patch | cut -d' ' -f1)" \
    "$(sha256sum "$bundle/app/frame-controller-models.py" | cut -d' ' -f1)" >> "$bundle/SOURCES"
printf 'common_c_commit=%s\npyrowave_build_sha256=%s\npyrowave_player_sha256=%s\n' \
    "$(git -C moonlight-common-c/moonlight-common-c rev-parse HEAD)" \
    "$(sha256sum packaging/steam-frame/pyrowave-build.patch | cut -d' ' -f1)" \
    "$(sha256sum packaging/steam-frame/pyrowave-player.patch | cut -d' ' -f1)" >> "$bundle/SOURCES"

printf 'headset_resume_patch_sha256=%s\n' "$(sha256sum packaging/steam-frame/headset-resume.patch | cut -d' ' -f1)" >> "$bundle/SOURCES"
printf 'video_profile_patch_sha256=%s\n' "$(sha256sum packaging/steam-frame/video-profile.patch | cut -d' ' -f1)" >> "$bundle/SOURCES"
for item in xr-diagnostics.patch device-hud.patch link-stats.patch clean-exit.patch next-stream.patch valve-fdm.patch supersample-status.patch roi-overlay.patch startup-dashboard.patch uplink-common.patch uplink-player.patch xr-uplink.c xr-uplink-state.c xr-uplink.h flat-supersample.patch sdr-warp.patch proc-sampler.patch layout-flush.patch picture-reset.patch xr-proc.c xr-proc.h; do
    printf '%s_sha256=%s\n' "$item" "$(sha256sum "packaging/steam-frame/$item" | cut -d' ' -f1)" >> "$bundle/SOURCES"
done
tarball=Moonlight-$CI_VERSION-linux-arm64.tar.gz
tar -czf "$scratch/$tarball" -C "$scratch" Moonlight-Steam-Frame

# Preserve the player's layout and its relative paths to libraries and assets.
desktop_id=com.moonlight_stream.Moonlight.SteamFrame
install -m 644 "packaging/steam-frame/$desktop_id.desktop" "$bundle/"
desktop-file-validate "$bundle/$desktop_id.desktop"
install -m 644 app/res/moonlight.svg "$bundle/$desktop_id.svg"
ln -s "$desktop_id.svg" "$bundle/.DirIcon"
ln -s launch.sh "$bundle/AppRun"

appimage=Moonlight-$CI_VERSION-aarch64.AppImage
mksquashfs "$bundle" "$scratch/appdir.squashfs" -noappend -all-root -comp gzip \
    -processors "${BUILD_JOBS:-$(nproc)}" -no-progress
cat "$build_dir/$runtime" "$scratch/appdir.squashfs" > "$scratch/$appimage"
chmod 755 "$scratch/$appimage"
for output in "$tarball" "$appimage"; do
    (cd "$scratch" && sha256sum "$output" > "$output.sha256")
    mv "$scratch/$output" "$scratch/$output.sha256" "$build_dir/"
    printf '%s\n' "$build_dir/$output"
done
