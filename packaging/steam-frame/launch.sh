#!/bin/sh
set -eu
app=$(dirname "$(readlink -f "$0")")/app

# Use the Qt plugins shipped beside the launcher and the headset's Mesa driver.
unset LD_LIBRARY_PATH QT_PLUGIN_PATH QML_IMPORT_PATH QML2_IMPORT_PATH QT_QPA_PLATFORMTHEME
unset MESA_GL_VERSION_OVERRIDE MESA_GLSL_VERSION_OVERRIDE
if [ -z "${XR_RUNTIME_JSON:-}" ] && [ ! -e "${XDG_CONFIG_HOME:-$HOME/.config}/openxr/1/active_runtime.json" ] &&
   [ -r /opt/steamvr/steamxr_linuxarm64.json ]; then
    export XR_RUNTIME_JSON=/opt/steamvr/steamxr_linuxarm64.json
fi

export MOONLIGHT_STEAM_FRAME_XR=1
cd "$app"
exec ./moonlight "$@"
