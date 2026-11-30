#!/usr/bin/env python3
"""Exercise the piped installer on Linux with isolated XDG data and offline downloads."""
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[2]
INSTALLER = ROOT / "scripts/install-steam-frame.sh"
ICON = ROOT / "app/deploy/steamlink/moonlight.png"
DESKTOP = "com.moonlight_stream.Moonlight.SteamFrame.desktop"


def executable(path, script):
    path.write_text("#!/bin/sh\nset -eu\n" + script)
    path.chmod(0o755)


def exercise(root):
    home = root / "home"
    data = home / "application data"
    install = data / "moonlight-steam-frame"
    desktop = data / "applications" / DESKTOP
    image, icon = install / "Moonlight.AppImage", install / "icon.png"
    payload = root / "download.AppImage"
    probe = root / "launched"
    config = home / ".config/Moonlight Game Streaming Project/Moonlight.conf"
    config.parent.mkdir(parents=True)
    config.write_text("existing paired host and profiles")
    other = install / "user-file.txt"
    tools = root / "bin"
    tools.mkdir()
    env = dict(os.environ, HOME=str(home), XDG_DATA_HOME=str(data), XDG_CONFIG_HOME=str(home / ".config"),
               PATH=f"{tools}:{os.environ['PATH']}", TEST_ARCH="aarch64", TEST_PROBE=str(probe),
               TEST_PAYLOAD=str(payload), TEST_ICON=str(ICON), TEST_ROOT=str(root))
    executable(tools / "uname", 'if [ "$1" = -m ]; then echo "$TEST_ARCH"; else exec /usr/bin/uname "$@"; fi\n')
    executable(tools / "curl", """
echo request >> "$TEST_ROOT/requests"
out=/dev/stdout
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o|--output) out=$2; shift ;;
        https://github.com/*/releases/download/*/*.AppImage) src=$TEST_PAYLOAD ;;
        https://raw.githubusercontent.com/*/app/deploy/steamlink/moonlight.png) src=$TEST_ICON ;;
    esac
    shift
done
cat "$src" > "$out"
""")
    # Fail one publication rename; rollback must still be able to rename its files.
    executable(tools / "mv", """
for dest do :; done
case "$dest" in
    */applications/*.desktop)
        if [ -e "$TEST_ROOT/fail-rename" ]; then rm "$TEST_ROOT/fail-rename"; exit 1; fi ;;
esac
exec /usr/bin/mv "$@"
""")
    source = INSTALLER.read_text()

    def release(version):
        body = f'#!/bin/sh\necho {version} > "$TEST_PROBE"\n'.encode()
        payload.write_bytes(body)
        digest = hashlib.sha256(body).hexdigest()
        # Pin the small fixture as a release in this copy; sha256sum remains the real tool.
        script, count = re.subn(r"(?m)^image_sha256='[0-9a-f]{64}'$", f"image_sha256='{digest}'", source)
        assert count == 1, "Could not set the fixture release digest"
        return script

    def run(script, *args, succeeds=True):
        result = subprocess.run(["bash", "-s", "--", *args], input=script, text=True,
                                capture_output=True, env=env, check=False)
        assert (result.returncode == 0) == succeeds, result.stdout + result.stderr

    def installed():
        return image.read_bytes(), icon.read_bytes(), desktop.read_bytes()

    def launch(entry, expected):
        probe.unlink(missing_ok=True)
        subprocess.run(["desktop-file-validate", entry], check=True)
        subprocess.run(["gio", "launch", entry], check=True, env=env)
        for _ in range(100):
            if probe.exists() and probe.read_text().strip() == expected:
                return
            time.sleep(0.05)
        raise AssertionError(f"Desktop entry did not start release {expected}")

    first = release("first")
    env["TEST_ARCH"] = "x86_64"
    run(first, succeeds=False)
    assert not (root / "requests").exists() and not image.exists()
    env["TEST_ARCH"] = "aarch64"
    (root / "fail-rename").touch()
    run(first, succeeds=False)
    assert not any(path.exists() for path in (image, icon, desktop)), "Partial first installation"
    run(first)
    previous = installed()
    assert previous[:2] == (payload.read_bytes(), ICON.read_bytes())
    other.write_text("keep")
    other_entry = desktop.with_name("another-application.desktop")
    other_entry.write_text("keep other application")
    requests = (root / "requests").read_bytes()
    run(first)
    assert installed() == previous and (root / "requests").read_bytes() == requests
    launch(desktop, "first")

    # Model a previous release whose artwork and desktop comment also changed.
    icon.write_bytes(b"previous release artwork")
    desktop.write_text(desktop.read_text().replace("Comment=", "Comment=Older version: "))
    previous = installed()
    second = release("second")
    payload.write_bytes(b"partial download")
    run(second, succeeds=False)
    assert installed() == previous, "Rejected download changed the working installation"
    second = release("second")
    (root / "fail-rename").touch()
    run(second, succeeds=False)
    assert not (root / "fail-rename").exists(), "The simulated publication failure was not exercised"
    assert installed() == previous, "Failed update left a partial installation"
    run(second)
    assert installed()[:2] == (payload.read_bytes(), ICON.read_bytes())
    launch(desktop, "second")

    requests = (root / "requests").read_bytes()
    run(second, "--uninstall")
    assert not any(path.exists() for path in (image, icon, desktop))
    assert (root / "requests").read_bytes() == requests
    assert other.read_text() == "keep" and other_entry.read_text() == "keep other application"
    assert config.read_text() == "existing paired host and profiles"

    special = home / "application data=100%"
    env["XDG_DATA_HOME"] = str(special)
    run(second)
    launch(special / "applications" / DESKTOP, "second")
    run(second, "--uninstall")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="moonlight installer ") as directory:
        exercise(Path(directory))
    print("Steam Frame installer regression checks passed")
