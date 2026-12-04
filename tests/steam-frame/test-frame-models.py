#!/usr/bin/env python3
"""Linux smoke test for the per-user controller cache, without SteamVR or Valve assets."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


SCRIPT = Path(__file__).resolve().parents[2] / "packaging/steam-frame/prepare-frame-models.sh"
HANDS = ("frame_controller_left", "frame_controller_right")
CONVERTER = """
import os, sys, time
from pathlib import Path
assert sys.flags.isolated
out, source = map(Path, sys.argv[1:])
print("converter diagnostic")
with (Path.home() / "calls").open("a") as log:
    log.write("called\\n")
for hand in ("frame_controller_left", "frame_controller_right"):
    if hand.endswith("right"):
        time.sleep(0.05)
        if os.getenv("INCOMPLETE"):
            sys.exit(int(os.environ["INCOMPLETE"]))
    mesh = source / hand / "body.obj"
    (out / (hand + ".model")).write_bytes(b"MXFM" + bytes(32) + mesh.read_bytes())
"""


def exercise(root):
    app = root / "read only AppImage"
    app.mkdir()
    script = app / SCRIPT.name
    shutil.copyfile(SCRIPT, script)
    converter = app / "frame-controller-models.py"
    converter.write_text(CONVERTER)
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
    converter.write_text(CONVERTER + "# new version\n")
    third = run()
    assert third != second and run(MLXR_FRAME_MODEL_TEXTURE="512") != third
    assert root / ".cache" in run(XDG_CACHE_HOME="relative").parents
    run(False, XDG_CACHE_HOME=str(mesh))  # not a writable directory
    converter.unlink()
    run(False)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        exercise(Path(directory))
    print("Steam Frame controller cache checks passed")
