#!/usr/bin/env bash
# Install the native Steam Frame client and register it in Steam's Launch a Program menu.
set -euo pipefail

image_url='https://github.com/Daviex/moonlight-qt/releases/download/steam-frame-a221c397/Moonlight-6.2.0-steam-frame-a221c397-aarch64.AppImage'
image_sha256='cf03b197f93d02468be8be76457f2b3bddd36a7e5094e42439eff900d4883ef6'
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

main() {
    local action=install
    if [[ $# == 1 && $1 == --uninstall ]]; then action=uninstall
    elif [[ $# != 0 ]]; then fail 'Usage: install-steam-frame.sh [--uninstall]'; fi

    local data_home=${XDG_DATA_HOME:-}
    if [[ $data_home != /* ]]; then data_home=$HOME/.local/share; fi
    local install_dir=$data_home/moonlight-steam-frame applications=$data_home/applications
    local image=$install_dir/Moonlight.AppImage icon=$install_dir/icon.png
    local entry=$applications/com.moonlight_stream.Moonlight.SteamFrame.desktop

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
    for destination in "$image" "$icon" "$entry"; do
        [[ ! -d $destination ]] || fail "A directory occupies the expected file path: $destination"
    done
    if [[ $action == uninstall ]]; then
        rm -f -- "$entry" "$image" "$icon"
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
    local new_image new_icon new_entry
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
    if [[ -L $entry ]] || ! cmp -s -- "$new_entry" "$entry"; then publish_file "$new_entry" "$entry"; fi
    printf 'Open the + (Launch a program) menu and select Moonlight for Steam Frame.\n'
}

# Keep execution last so a truncated download cannot start an installation.
{ main "$@"; }
