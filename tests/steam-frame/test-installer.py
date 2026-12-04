#!/usr/bin/env python3
"""Exercise the piped installer on Linux with isolated XDG data and offline downloads."""
import hashlib
import os
from pathlib import Path
import re
import shutil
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


def shortcut_database(records):
    """Encode the KeyValues types Steam uses for appids, strings, records and tags."""
    def field(key, value):
        name = os.fsencode(key) + b"\0"
        if isinstance(value, dict):
            return b"\0" + name + b"".join(field(k, v) for k, v in value.items()) + b"\x08"
        if isinstance(value, int):
            return b"\x02" + name + value.to_bytes(4, "little")
        return b"\x01" + name + os.fsencode(value) + b"\0"

    return field("shortcuts", {str(i): record for i, record in enumerate(records)}) + b"\x08"


def exercise_steam(root, env, script, run, launch):
    home = Path(env["HOME"])
    data = Path(env["XDG_DATA_HOME"])
    steam = home / ".local/share/Steam"
    (home / ".steam").mkdir()
    (home / ".steam/steam").symlink_to(steam, target_is_directory=True)
    active = steam / "userdata/1234/config/shortcuts.vdf"
    inactive = steam / "userdata/2345/config/shortcuts.vdf"
    image = data / "moonlight-steam-frame/Moonlight.AppImage"
    descriptor = image.with_name("Moonlight.desktop")
    menu = data / "applications" / DESKTOP
    for path in (active.parent, inactive.parent, steam / "config"):
        path.mkdir(parents=True)
    (steam / "config/loginusers.vdf").write_text(
        '"users"\n{\n' + ''.join(
            f'"{76561197960265728 + account}"\n{{\n"PersonaName" "name {{literal}}"\n'
            f'"MostRecent" "{recent}"\n}}\n' for account, recent in ((2345, 0), (1234, 1))
        ) + '}\n')
    # Names are editable, and another shortcut to the same executable may launch a game directly.
    others = [{"AppName": "Moonlight for Steam Frame", "exe": str(image) + ".copy", "appid": 0x80001111},
              {"exe": str(image), "LaunchOptions": "stream host Desktop", "appid": 0x80002222}]
    appid = 0xF1234567
    valid = {"TAGS": {"0": "OpenXR", "1": "Favourites"}, "ExE": f'"{image}"',
             "appname": "My PC", "LAUNCHOPTIONS": "", "aPpId": appid}
    old_account = shortcut_database([{**valid, "aPpId": 0x80003333}])
    inactive.write_bytes(old_account)
    active.write_bytes(shortcut_database(others))
    after_import = shortcut_database([*others, valid])
    (root / "imported.vdf").write_bytes(after_import)
    env["TEST_LIBRARY"] = str(active)
    tools = root / "bin"
    executable(tools / "steam", 'printf "%s\\n" "$@" > "$TEST_PROBE"\n')
    executable(tools / "steamos-add-to-steam", """
test "$#" = 1
printf '%s\\n' "$1" >> "$TEST_ROOT/imports"
if [ -e "$TEST_ROOT/save-later" ]; then exit 0; fi
cp -- "$TEST_ROOT/imported.vdf" "$TEST_LIBRARY"
""")
    imports = root / "imports"
    settings = root / "eye-resolution"
    key = f"steam.app.{appid}.resolutionOverride"
    executable(tools / "pgrep", 'test "$2" = vrserver\n')
    executable(tools / "vrcmd", """
case "$1" in
    --settings-int)
        if [ -f "$TEST_ROOT/eye-resolution" ]; then cat "$TEST_ROOT/eye-resolution"; fi ;;
    --set-settings-int) echo "$2=$3" > "$TEST_ROOT/eye-resolution" ;;
    *) exit 1 ;;
esac
""")
    run(script)
    assert settings.read_text().strip() == f"{key}=3408"
    settings.write_text(f"{key}=2304\n")
    assert imports.read_text().splitlines() == [str(descriptor)], "Expected one private Steam import"
    assert active.read_bytes() == after_import and inactive.read_bytes() == old_account
    launch(descriptor, "second")
    target_uri = f"steam://rungameid/{(appid << 32) | 0x02000000}"
    launcher = image.with_name("launch-moonlight")
    assert os.access(launcher, os.X_OK) and "steam://" not in menu.read_text()
    assert f"TryExec={launcher}" in menu.read_text()
    launch(menu, target_uri)
    # Reinstalling a legacy Steam URI entry must restore the dedicated executable.
    menu.write_text("\n".join(f"Exec=steam {target_uri}" if row.startswith("Exec=") else row
                              for row in descriptor.read_text().splitlines()) + "\n")
    launcher.unlink()
    run(script)
    assert launcher.is_file() and "steam://" not in menu.read_text()
    assert settings.read_text().strip() == f"{key}=2304", "Custom render resolution was overwritten"
    assert imports.read_text().splitlines() == [str(descriptor)], "Reinstall created a duplicate shortcut"
    launch(menu, target_uri)
    active.write_bytes(b"partial binary KeyValues")
    settings.unlink()
    run(script)
    assert not settings.exists(), "Changed SteamVR settings for an unverified shortcut"
    launch(menu, target_uri)
    assert active.read_bytes() == b"partial binary KeyValues", "Installer rewrote Steam's database"
    active.write_bytes(after_import)
    run(script, "--uninstall")
    assert not any(p.exists() for p in (menu, descriptor, image, launcher))
    assert active.read_bytes() == after_import and inactive.read_bytes() == old_account

    active.write_bytes(b"partial binary KeyValues")
    run(script)
    launch(menu, "second")
    assert active.read_bytes() == b"partial binary KeyValues" and inactive.read_bytes() == old_account
    assert imports.read_text().splitlines() == [str(descriptor)]
    run(script, "--uninstall")

    # Steam may return from its add helper before it flushes shortcuts.vdf.
    active.write_bytes(shortcut_database(others))
    (root / "save-later").touch()
    run(script)
    launch(menu, "second")
    run(script)
    assert imports.read_text().splitlines() == [str(descriptor)] * 2, "Duplicated the pending Steam request"
    pending = image.with_name(".steam-shortcut-pending")
    assert pending.read_text().split()[0] == "1234"
    pending.write_text(f"1234 {int(time.time()) - 90}\n")
    (root / "save-later").unlink()
    run(script)
    launch(menu, target_uri)
    assert imports.read_text().splitlines() == [str(descriptor)] * 3 and not pending.exists()
    run(script, "--uninstall")
    assert active.read_bytes() == after_import

    # Some SteamOS helpers cannot handle quotes in the import path. The direct entry still works.
    quoted = home / 'data with "quotes"'
    env["XDG_DATA_HOME"] = str(quoted)
    run(script)
    launch(quoted / "applications" / DESKTOP, "second")
    assert imports.read_text().splitlines() == [str(descriptor)] * 3
    run(script, "--uninstall")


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
    # Keep the real Steam client and its registration helper out of this test, even on SteamOS.
    for program in ("bash", "cat", "chmod", "cmp", "cp", "flock", "gio", "install", "ln", "mkdir",
                    "mktemp", "python3", "rm", "rmdir", "sed", "sha256sum", "env", "timeout"):
        (tools / program).symlink_to(shutil.which(program))
    env = dict(os.environ, HOME=str(home), XDG_DATA_HOME=str(data), XDG_CONFIG_HOME=str(home / ".config"),
               PATH=str(tools), TEST_ARCH="aarch64", TEST_PROBE=str(probe),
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
    source = INSTALLER.read_text().replace("/opt/steamvr/bin/linuxarm64/vrcmd", '"$TEST_ROOT/bin/vrcmd"')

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

    env["XDG_DATA_HOME"] = str(data)
    exercise_steam(root, env, second, run, launch)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="moonlight installer ") as directory:
        exercise(Path(directory))
    print("Steam Frame installer regression checks passed")
