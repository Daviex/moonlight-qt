#!/bin/sh
set -eu
app=$(dirname "$(readlink -f "$0")")/app

# The player opens its log and report notes directly. Prepare their writable
# directories on first launch, including when the bundle is mounted read-only.
report_root=$HOME/Games/MoonlightXRNative
log_dir=${MLXR_LOG_DIR:-$report_root}
case $log_dir in /*) ;; *) log_dir=$PWD/$log_dir ;; esac
(umask 077 && mkdir -p -- "$report_root/reports" "$log_dir") || true
export MLXR_LOG_DIR="$log_dir"

# Use the Qt plugins shipped beside the launcher and the headset's Mesa driver.
unset LD_LIBRARY_PATH QT_PLUGIN_PATH QML_IMPORT_PATH QML2_IMPORT_PATH QT_QPA_PLATFORMTHEME
unset MESA_GL_VERSION_OVERRIDE MESA_GLSL_VERSION_OVERRIDE
if [ -z "${XR_RUNTIME_JSON:-}" ] && [ ! -e "${XDG_CONFIG_HOME:-$HOME/.config}/openxr/1/active_runtime.json" ] &&
   [ -r /opt/steamvr/steamxr_linuxarm64.json ]; then
    export XR_RUNTIME_JSON=/opt/steamvr/steamxr_linuxarm64.json
fi

export MOONLIGHT_STEAM_FRAME_XR=1
cd "$app"
if [ "${1:-}" = --pyrowave-probe ]; then
    shift
    exec ./moonlight-pyrowave-probe "$@"
fi
unset MLXR_FRAME_MODELS_DIR
case ${1:-} in
    --help|--version|-h|-v) ;;
    *)
        if models=$(sh "$app/prepare-frame-models.sh"); then
            export MLXR_FRAME_MODELS_DIR="$models"
        fi
        ;;
esac
exec ./moonlight "$@"
