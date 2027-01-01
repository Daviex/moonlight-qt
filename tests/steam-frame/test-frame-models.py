#!/usr/bin/env python3
"""Test the controller cache without SteamVR. Pass mlxr-frame-tools to test real conversion too."""
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib


SCRIPT = Path(__file__).resolve().parents[2] / "packaging/steam-frame/prepare-frame-models.sh"
HANDS = ("frame_controller_left", "frame_controller_right")
CONVERTER = """#!/usr/bin/env python3
import os, struct, sys, time
from pathlib import Path
assert sys.argv[1] == "frame-models"
out, source = map(Path, sys.argv[2:])
print("converter diagnostic")
with (Path.home() / "calls").open("a") as log:
    log.write("called\\n")
for hand in ("frame_controller_left", "frame_controller_right"):
    if hand.endswith("right"):
        time.sleep(0.05)
        if os.getenv("INCOMPLETE"):
            sys.exit(int(os.environ["INCOMPLETE"]))
    mesh = source / hand / "body.obj"
    header = struct.pack("<4s7I", b"MXFM", 2, 3, 3, 1, 1, 1, 0)
    (out / (hand + ".model")).write_bytes(header + mesh.read_bytes().rjust(208 + 144 + 12 + 8, b"\\0"))
"""


def exercise(root):
    app = root / "read only AppImage"
    app.mkdir()
    script = app / SCRIPT.name
    shutil.copyfile(SCRIPT, script)
    converter = app / "mlxr-frame-tools"
    converter.write_text(CONVERTER)
    converter.chmod(0o755)
    source = root / "SteamVR render models"
    cache = root / "my cache"
    env = {"HOME": str(root), "XDG_CACHE_HOME": str(cache), "PATH": os.environ["PATH"]}
    command = ["sh", script, source]

    def run(success=True, **extra):
        result = subprocess.run(command, env={**env, **extra}, capture_output=True, text=True, timeout=10)
        if not success:
            assert result.returncode and not result.stdout and result.stderr, result
            return
        assert result.returncode == 0, result
        path = Path(result.stdout.rstrip("\n"))
        assert path.is_absolute() and result.stdout == str(path) + "\n"
        assert all((path / (hand + ".model")).is_file() for hand in HANDS)
        return path

    calls = root / "calls"
    run(False)  # SteamVR absent
    for hand in HANDS:
        (source / hand).mkdir(parents=True)
        (source / hand / (hand + ".json")).write_text("{}")
        (source / hand / "body.obj").write_text(hand)
    app.chmod(0o555)
    try:
        first = run()
        assert cache in first.parents and run() == first
        assert calls.read_text().splitlines() == ["called"]
    finally:
        app.chmod(0o755)

    mesh = source / HANDS[1] / "body.obj"
    mesh.write_text("changed")
    run(False, INCOMPLETE="1")  # converter fails after the first file
    run(False, INCOMPLETE="0")  # exits successfully with only one hand
    assert len(list(cache.rglob("*.model"))) == 2
    assert (first / (HANDS[1] + ".model")).read_bytes().endswith(HANDS[1].encode())

    # Two launches see the same complete generation and convert only once.
    processes = [subprocess.Popen(command, env=env, stdout=subprocess.PIPE, text=True) for _ in range(2)]
    paths = [proc.communicate(timeout=10)[0] for proc in processes]
    assert all(proc.returncode == 0 for proc in processes) and paths[0] == paths[1]
    second = run()
    assert paths[0] == str(second) + "\n" and first != second
    assert len(calls.read_text().splitlines()) == 4
    (second / (HANDS[0] + ".model")).unlink()
    assert run() == second  # repair an incomplete cache
    broken = second / (HANDS[1] + ".model")
    intact = broken.read_bytes()
    broken.write_bytes(intact[:-1])
    assert run() == second and broken.read_bytes() == intact
    converter.write_text(CONVERTER + "# new version\n")
    third = run()
    assert third != second and run(MLXR_FRAME_MODEL_TEXTURE="512") != third
    assert root / ".cache" in run(XDG_CACHE_HOME="relative").parents
    run(False, XDG_CACHE_HOME=str(mesh))  # not a writable directory
    converter.unlink()
    run(False)


def exercise_native(root, tool):
    # Two synthetic triangles and 1x1 textures. No installed SteamVR or display needed.
    script = root / SCRIPT.name
    shutil.copyfile(SCRIPT, script)
    (root / "mlxr-frame-tools").symlink_to(tool.resolve(strict=True))
    source = root / "synthetic render models"

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    for index, hand in enumerate(HANDS):
        directory = source / hand
        directory.mkdir(parents=True)
        (directory / (hand + ".json")).write_text(
            '{"components":{"body":{"filename":"body.obj"},"openxr_grip":{"component_local":{"origin":[0,0,0]}}}}')
        (directory / "body.obj").write_text(
            "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nvn 0 0 1\nf 1/1/1 2/2/1 3/3/1\n")
        (directory / (hand + "_color.png")).write_bytes(
            b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes([0, 100 + index, 42, 3]))) + chunk(b"IEND", b""))

    env = {"HOME": str(root), "PATH": os.environ["PATH"]}
    result = subprocess.run(["sh", script, source], env=env, capture_output=True, text=True, timeout=30)
    assert result.returncode == 0, result
    models = Path(result.stdout.rstrip("\n"))
    assert root / ".cache" in models.parents
    for index, hand in enumerate(HANDS):
        data = (models / (hand + ".model")).read_bytes()
        assert struct.unpack_from("<4s7I", data) == (b"MXFM", 2, 3, 3, 1, 1, 1, 0)
        assert data[-8:-5] == bytes([100 + index, 42, 3])


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        exercise(Path(directory))
    if len(sys.argv) > 1:
        with tempfile.TemporaryDirectory() as directory:
            exercise_native(Path(directory), Path(sys.argv[1]))
        print("Steam Frame native model conversion passed")
    print("Steam Frame controller cache checks passed")
