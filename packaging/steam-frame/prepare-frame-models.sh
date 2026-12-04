#!/bin/sh
# Valve's controller artwork stays on the user's Frame. Only the resulting
# directory goes to stdout, for launch.sh to export to the native player.
set -eu
umask 077
app=$(dirname "$(readlink -f "$0")")
exec python3 -I - "$app/frame-controller-models.py" "$@" <<'PY'
import fcntl
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile


converter = Path(sys.argv[1])
hands = ("frame_controller_left", "frame_controller_right")


def source_directory():
    # An explicit render-model directory also supports nonstandard SteamVR installs.
    if len(sys.argv) == 3:
        choices = [Path(sys.argv[2])]
    else:
        home = Path.home()
        roots = (Path("/opt/steamvr"), home / ".local/share/Steam/steamapps/common/SteamVR",
                 home / ".steam/steam/steamapps/common/SteamVR")
        choices = [root / "drivers/frame_controller/resources/rendermodels" for root in roots]
    for root in choices:
        if all((root / hand / (hand + ".json")).is_file() for hand in hands):
            return root
    raise FileNotFoundError("SteamVR controller models unavailable")


def fingerprint(source):
    # AppImage mount points change between launches. Hash relative names and
    # contents, including optional normal, roughness and occlusion maps.
    digest = hashlib.sha256(converter.read_bytes())
    for name in ("MLXR_FRAME_MODEL_TEXTURE", "MLXR_FRAME_MODEL_TRIANGLES"):
        digest.update(os.fsencode(os.getenv(name) or "0") + b"\0")
    for hand in hands:
        for path in sorted((source / hand).rglob("*")):
            if path.is_file():
                digest.update(os.fsencode(path.relative_to(source)) + b"\0")
                digest.update(hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def complete(directory):
    for hand in hands:
        model = directory / (hand + ".model")
        if not model.is_file() or model.stat().st_size <= 32:
            return False
        with model.open("rb") as stream:
            if stream.read(4) != b"MXFM":
                return False
    return True


def prepare():
    source = source_directory()
    cache = Path(os.getenv("XDG_CACHE_HOME", ""))
    if not cache.is_absolute():
        cache = Path.home() / ".cache"
    cache = cache / "moonlight-steam-frame/controllers"
    cache.mkdir(parents=True, exist_ok=True)
    key = fingerprint(source)
    target = cache / key
    with (cache / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if complete(target):
            return target
        # Never overwrite one hand while a running player is loading the other.
        with tempfile.TemporaryDirectory(dir=cache) as staging:
            pair = Path(staging) / "pair"
            pair.mkdir()
            subprocess.run([sys.executable, "-I", converter, pair, source],
                           stdout=sys.stderr, check=True)
            if not complete(pair) or fingerprint(source) != key:
                raise ValueError("incomplete pair or SteamVR changed during conversion")
            if target.exists():
                target.rename(Path(staging) / "incomplete")
            pair.rename(target)
    return target


try:
    print(prepare())
except (OSError, ValueError, subprocess.CalledProcessError) as error:
    sys.exit(f"Moonlight controller models: {error}")
PY
