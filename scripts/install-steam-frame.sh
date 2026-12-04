#!/usr/bin/env bash
# Install the native Steam Frame client and register it in Steam's Launch a Program menu.
set -euo pipefail

image_url='https://github.com/Daviex/moonlight-qt/releases/download/steam-frame-9c31ae5b/Moonlight-6.2.0-steam-frame-9c31ae5b-aarch64.AppImage'
image_sha256='d82ef06ddaf55f765411aa6c1bb1ffaa80672a1542658cedca5ee5677db44c10'
icon_url='https://raw.githubusercontent.com/Daviex/moonlight-qt/a221c397856d3dfca51c7b7272c02d37d4b56e0f/app/deploy/steamlink/moonlight.png'
icon_sha256='6f73546965b091f2e0b1be247f66299ca9a8bf38e6ef19d10ddfa5655fb10de1'

fail() { printf '%s\n' "$*" >&2; exit 1; }

matches_digest() {
    local file=$1 digest=$2 actual
    [[ -f $file && ! -L $file ]] || return 1
    actual=$(sha256sum < "$file") || return 1
    [[ ${actual%% *} == "$digest" ]]
}

stage_asset() {
    local installed=$1 temporary=$2 url=$3 digest=$4 mode=$5
    if matches_digest "$installed" "$digest"; then return; fi
    printf 'Downloading %s\n' "${url##*/}"
    curl --disable --fail --location --silent --show-error --retry 3 --connect-timeout 20 \
        --proto '=https' --proto-redir '=https' --output "$temporary" "$url"
    matches_digest "$temporary" "$digest" || fail "SHA-256 mismatch for ${url##*/}"
    chmod "$mode" "$temporary"
}

# Desktop-entry string unescaping precedes the additional Exec quoting rules.
desktop_string() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    printf '%s' "${s//$'\t'/\\t}"
}

desktop_exec() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//\$/\\\$}
    s=${s//\`/\\\`}
    printf '"%s"' "$(desktop_string "${s//%/%%}")"
}

# Steam assigns each non-Steam shortcut a random appid. Let SteamOS register
# the real executable, then read the result from the current user's library.
steam_game_id() {
    python3 - "$@" <<'PY'
import os
from pathlib import Path
import re
import subprocess
import sys
import time

image, descriptor, pending = map(Path, sys.argv[1:])
home = Path.home()


def account_directory():
    data_home = Path(os.environ.get("XDG_DATA_HOME", ""))
    roots = (home / ".steam/steam", home / ".steam/root",
             (data_home if data_home.is_absolute() else home / ".local/share") / "Steam",
             home / ".local/share/Steam")
    root = next((path for path in roots if (path / "userdata").is_dir()), None)
    if not root:
        raise ValueError("Steam user data is unavailable")
    accounts = {int(p.name): p for p in (root / "userdata").iterdir()
                if p.name.isascii() and p.name.isdigit() and int(p.name) and p.is_dir()}
    if len(accounts) == 1:
        return next(iter(accounts.values()))
    # loginusers.vdf contains a flat block of quoted key/value pairs per SteamID64.
    # Parse quoted tokens so names containing braces or quotes don't split a block.
    logins = (root / "config/loginusers.vdf").read_text(encoding="utf-8-sig")
    quoted = r'"((?:\\.|[^"\\])*)"'
    users = {}
    for steam_id, block in re.findall(r'"([0-9]+)"\s*\{((?:[^"{}]|"(?:\\.|[^"\\])*")*)\}', logins):
        users[int(steam_id) & 0xffffffff] = {
            key.lower(): value for key, value in re.findall(quoted + r'\s*' + quoted, block)
        }
    for flag in ("mostrecent", "autologin"):
        active = [key for key, fields in users.items() if fields.get(flag) == "1"]
        if len(active) == 1 and active[0] in accounts:
            return accounts[active[0]]
    raise ValueError("the active Steam account could not be identified")


def shortcut_id(path):
    try:
        data = path.read_bytes()
    except FileNotFoundError:
        return None
    cursor = 0

    def string():
        nonlocal cursor
        end = data.index(b"\0", cursor)
        value = data[cursor:end]
        cursor = end + 1
        return value

    def section(depth):
        nonlocal cursor
        fields = {}
        while cursor < len(data) and depth < 32:
            kind = data[cursor]
            cursor += 1
            if kind == 8:  # End of this binary KeyValues object.
                return fields
            key = string().lower()
            if kind == 0:
                fields[key] = section(depth + 1)
            elif kind == 1:
                fields[key] = string()
            elif kind == 5:
                # UTF-16 fields end on an aligned two-byte NUL.
                while cursor + 2 <= len(data) and data[cursor:cursor + 2] != b"\0\0":
                    cursor += 2
                cursor += 2
            elif kind in (2, 3, 4, 6, 7, 10):
                length = 8 if kind in (7, 10) else 4
                if cursor + length > len(data):
                    break
                if kind == 2:
                    fields[key] = int.from_bytes(data[cursor:cursor + length], "little")
                cursor += length
            else:
                raise ValueError("unrecognized Steam shortcut file format")
        raise ValueError("incomplete Steam shortcut file")

    shortcuts = section(0).get(b"shortcuts")
    if not isinstance(shortcuts, dict) or cursor != len(data):
        raise ValueError("invalid Steam shortcut file")
    executable = os.fsencode(image)
    matches = set()
    for item in shortcuts.values():
        if not isinstance(item, dict):
            continue
        if item.get(b"exe") not in (executable, b'"' + executable + b'"'):
            continue
        # A user-created "stream PC Game" entry for the same binary is
        # a separate game, not a way to enter the Moonlight launcher.
        options = item.get(b"launchoptions", b"")
        if not isinstance(options, bytes):
            raise ValueError("invalid Steam shortcut launch options")
        if options.strip():
            continue
        appid = item.get(b"appid")
        if not isinstance(appid, int) or not 0x80000000 <= appid <= 0xffffffff:
            raise ValueError("invalid non-Steam appid")
        matches.add(appid)
    if len(matches) > 1:
        raise ValueError("more than one Steam shortcut launches this AppImage")
    return next(iter(matches), None)


def register():
    account = account_directory()
    library = account / "config/shortcuts.vdf"
    appid = shortcut_id(library)
    requests = {}
    if pending.is_file():
        for line in pending.read_text().splitlines():
            user, _, timestamp = line.partition(" ")
            if user.isdigit() and timestamp.isdigit():
                requests[user] = int(timestamp)

    def save_requests():
        if requests:
            pending.write_text("".join(f"{user} {stamp}\n" for user, stamp in requests.items()))
        else:
            pending.unlink(missing_ok=True)

    if appid is None:
        # Steam acknowledges requests asynchronously. Suppress immediate duplicates
        # but allow another attempt after a lost request or Steam restart.
        now = int(time.time())
        if not 0 <= now - requests.get(account.name, 0) < 60:
            # Desktop Exec requires an env wrapper for certain special paths.
            # In that case import the executable directly so Steam stores its real path.
            target = image if re.search("[%=]", str(image)) else descriptor
            # Some SteamOS helpers interpolate the canonical filename inside a
            # Python string. Leave unusual paths for Steam's own file chooser.
            if re.search(r'["\\\x00-\x1f\x7f]', os.path.realpath(target)):
                raise ValueError("use Steam's Add a Non-Steam Game chooser for this installation path")
            requests[account.name] = now
            save_requests()
            result = subprocess.run(["steamos-add-to-steam", target], stdin=subprocess.DEVNULL,
                                    stdout=sys.stderr, check=False)
            if result.returncode:
                requests.pop(account.name)
                save_requests()
                raise ValueError("Steam declined the add request")
        for _ in range(25):
            time.sleep(0.2)
            appid = shortcut_id(library)
            if appid is not None:
                break
        if appid is None:
            raise ValueError("Steam has not saved the shortcut; retry in one minute with Steam running")
    if account.name in requests:
        requests.pop(account.name)
        save_requests()
    return (appid << 32) | 0x02000000


try:
    print(register())
except (OSError, ValueError) as error:
    print(f"Steam shortcut: {error}.", file=sys.stderr)
    sys.exit(1)
PY
}

publish_file() {
    local staged=$1 target=$2 backup=$1.previous
    [[ ! -e $backup && ! -L $backup ]] || fail "Temporary backup already exists: $backup"
    staged_files+=("$staged")
    targets+=("$target")
    if [[ -e $target || -L $target ]]; then
        # Keep the previous inode without making a second copy of the AppImage.
        ln -PT -- "$target" "$backup" 2>/dev/null || cp -aT --reflink=auto -- "$target" "$backup"
    fi
    mv -fT -- "$staged" "$target"
}

cleanup() {
    local status=$? i staged target backup
    trap - EXIT INT TERM
    for ((i=${#targets[@]}-1; i>=0; i--)); do
        staged=${staged_files[i]} target=${targets[i]} backup=${staged_files[i]}.previous
        if ((status != 0)) && [[ ! -e $staged ]]; then
            if [[ -e $backup || -L $backup ]]; then
                mv -fT -- "$backup" "$target" || printf 'Previous file retained at %s\n' "$backup" >&2
            else
                rm -f -- "$target"
            fi
        else
            rm -f -- "$backup"
        fi
    done
    rm -f -- "${temp_files[@]}"
}

# A 1440p stream can still look soft when OpenXR projects it into the
# Frame's default 1728px eye textures. Keep explicit SteamVR choices intact.
configure_eye_resolution() {
    local vrcmd=/opt/steamvr/bin/linuxarm64/vrcmd appid key current
    [[ -x $vrcmd ]] && pgrep -x vrserver >/dev/null || return 0
    # Non-Steam game IDs exceed signed 64-bit. Extract the unsigned high word.
    appid=$(python3 -c 'import sys; print(int(sys.argv[1]) >> 32)' "$1") || return 0
    key="steam.app.$appid.resolutionOverride"
    current=$(env -u LD_LIBRARY_PATH timeout 8 "$vrcmd" --settings-int "$key" 2>/dev/null) || return 0
    [[ -z $current || $current == "$key=0" ]] || return 0
    if env -u LD_LIBRARY_PATH timeout 8 "$vrcmd" --set-settings-int "$key" 3408 >/dev/null 2>&1; then
        printf 'SteamVR render resolution for Moonlight set to 3408 per eye for the next session.\n'
    else
        printf 'Could not set Moonlight render resolution. Check SteamVR per-application video settings.\n' >&2
    fi
}

main() {
    local action=install
    if [[ $# == 1 && $1 == --uninstall ]]; then action=uninstall
    elif [[ $# != 0 ]]; then fail 'Usage: install-steam-frame.sh [--uninstall]'; fi

    local data_home=${XDG_DATA_HOME:-}
    if [[ $data_home != /* ]]; then data_home=$HOME/.local/share; fi
    local install_dir=$data_home/moonlight-steam-frame applications=$data_home/applications
    local image=$install_dir/Moonlight.AppImage icon=$install_dir/icon.png
    local launcher=$install_dir/launch-moonlight
    local entry=$applications/com.moonlight_stream.Moonlight.SteamFrame.desktop
    local import_entry=$install_dir/Moonlight.desktop pending=$install_dir/.steam-shortcut-pending

    if [[ $action == install ]]; then
        [[ $(uname -s) == Linux ]] || fail 'This package requires ARM64 Linux.'
        case $(uname -m) in aarch64|arm64) ;; *) fail 'This package requires ARM64 Linux.' ;; esac
        mkdir -p -- "$data_home"
    elif [[ ! -d $data_home ]]; then
        return 0
    fi

    # Lock a persistent directory inode so install and uninstall never race over a removed lock file.
    exec 9< "$data_home"
    flock -x 9
    [[ ! -L $install_dir ]] || fail "Refusing to modify a linked installation directory: $install_dir"
    local destination
    for destination in "$image" "$icon" "$entry" "$import_entry" "$pending" "$launcher"; do
        [[ ! -d $destination ]] || fail "A directory occupies the expected file path: $destination"
    done
    if [[ $action == uninstall ]]; then
        if [[ -f $import_entry ]]; then
            printf 'In Steam Library, use Manage > Remove non-Steam game for Moonlight for Steam Frame.\n'
        fi
        rm -f -- "$entry" "$image" "$icon" "$import_entry" "$pending" "$launcher"
        if [[ -d $install_dir ]]; then rmdir --ignore-fail-on-non-empty -- "$install_dir"; fi
        printf 'Moonlight for Steam Frame removed.\n'
        return
    fi

    mkdir -p -- "$install_dir" "$applications"
    # Globals keep the EXIT trap valid after main returns. Each temporary file
    # lives beside its destination so a rename never crosses filesystems.
    temp_files=() staged_files=() targets=()
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    local new_image new_icon new_entry new_import steam_entry steam_available=false
    new_image=$(mktemp -- "$install_dir/.Moonlight.AppImage.XXXXXXXX"); temp_files+=("$new_image")
    new_icon=$(mktemp -- "$install_dir/.icon.png.XXXXXXXX"); temp_files+=("$new_icon")
    new_entry=$(mktemp -- "$applications/.moonlight-steam-frame.XXXXXXXX"); temp_files+=("$new_entry")
    stage_asset "$image" "$new_image" "$image_url" "$image_sha256" 0755
    stage_asset "$icon" "$new_icon" "$icon_url" "$icon_sha256" 0644
    local command
    if [[ $image == *[%=]* ]]; then
        # '=' is invalid in Exec's program name. GIO looks up that name before expanding '%%'.
        command="/usr/bin/env -C $(desktop_exec "$install_dir") ./Moonlight.AppImage"
    else
        command=$(desktop_exec "$image")
    fi
    cat > "$new_entry" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Moonlight for Steam Frame
Comment=Play games from your PC on a virtual screen in OpenXR
Exec=$command
Icon=$(desktop_string "$icon")
Terminal=false
Categories=Game;
DESKTOP
    chmod 0644 "$new_entry"

    # Verify both downloads before replacing a working installation. Publish the menu entry last.
    if [[ -s $new_icon ]]; then publish_file "$new_icon" "$icon"; fi
    if [[ -s $new_image ]]; then publish_file "$new_image" "$image"; fi
    if [[ ! -x $image ]]; then chmod u+x -- "$image"; fi
    if command -v steamos-add-to-steam >/dev/null && command -v steam >/dev/null && command -v python3 >/dev/null; then
        steam_available=true
        [[ ! -L $pending && ( ! -e $pending || -f $pending ) ]] || fail "Invalid Steam request file: $pending"
        new_import=$(mktemp -- "$install_dir/.Moonlight.desktop.XXXXXXXX"); temp_files+=("$new_import")
        # Steam always imports the actual program, even after + starts routing through Steam.
        install -m 0644 -- "$new_entry" "$new_import"
        if [[ -L $import_entry ]] || ! cmp -s -- "$new_import" "$import_entry"; then
            publish_file "$new_import" "$import_entry"
        fi
        steam_entry=$(mktemp -- "$applications/.moonlight-steam-frame.XXXXXXXX"); temp_files+=("$steam_entry")
        # Preserve the last working route during an update until Steam confirms the ID.
        local old_id=
        if [[ -f $entry && ! -L $entry ]]; then
            old_id=$(sed -nE 's@^(Exec=steam steam://rungameid/|X-Moonlight-SteamGameId=)([0-9]{1,20})$@\2@p' "$entry")
        fi
        if [[ $old_id =~ ^[0-9]{1,20}$ ]]; then
            cat -- "$entry" > "$new_entry"
        fi
    fi
    if [[ -L $entry ]] || ! cmp -s -- "$new_entry" "$entry"; then publish_file "$new_entry" "$entry"; fi
    if [[ $steam_available == true ]]; then
        # The AppImage and a working menu entry are now installed. Let Steam register
        # its own library record. An unavailable client leaves the direct launcher usable.
        local game_id verified_id=
        if ! game_id=$(steam_game_id "$image" "$import_entry" "$pending"); then
            printf 'For Steam Input, add the AppImage to your Steam Library if missing, then rerun the installer.\n' >&2
            game_id=$old_id
        else
            verified_id=$game_id
        fi
        if [[ $game_id =~ ^[0-9]{1,20}$ ]]; then
            # Give Launch a program its own executable instead of advertising
            # another copy of Steam. The library shortcut still runs the image.
            local helper line
            helper=$(mktemp -- "$install_dir/.launch-moonlight.XXXXXXXX"); temp_files+=("$helper")
            printf '#!/bin/sh\nexec steam steam://rungameid/%s\n' "$game_id" > "$helper"
            chmod 0755 "$helper"
            if [[ ! -x $launcher || -L $launcher ]] || ! cmp -s -- "$helper" "$launcher"; then
                publish_file "$helper" "$launcher"
            fi
            if [[ $launcher =~ ^/[a-zA-Z0-9_./-]+$ ]]; then
                command=$launcher
            elif [[ $launcher == *[%=]* ]]; then
                command="/usr/bin/env -C $(desktop_exec "$install_dir") ./launch-moonlight"
            else
                command=$(desktop_exec "$launcher")
            fi
            while IFS= read -r line; do
                if [[ $line == Exec=* ]]; then
                    printf 'Exec=%s\nTryExec=%s\nX-Moonlight-SteamGameId=%s\n' \
                        "$command" "$(desktop_string "$launcher")" "$game_id"
                else
                    printf '%s\n' "$line"
                fi
            done < "$import_entry" > "$steam_entry"
        else
            cat -- "$entry" > "$steam_entry"
        fi
        if cmp -s -- "$steam_entry" "$entry" || { chmod 0644 "$steam_entry" && mv -fT -- "$steam_entry" "$entry"; }; then
            if [[ -n $game_id ]]; then
                printf 'Moonlight will launch through Steam with its own controller layout.\n'
                if [[ -n $verified_id ]]; then configure_eye_resolution "$verified_id"; fi
            fi
        else
            printf 'Open Moonlight for Steam Frame from your Steam Library to use its controller layout.\n' >&2
        fi
    fi
    printf 'Open the + (Launch a program) menu and select Moonlight for Steam Frame.\n'
}

# Keep execution last so a truncated download cannot start an installation.
{ main "$@"; }
