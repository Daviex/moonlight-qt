#!/usr/bin/env bash
# Install from a trusted checkout or a bundle containing this script, guard.py
# and both systemd units. Only the socket is enabled at boot.
set -euo pipefail
export PATH=/usr/bin:/bin
umask 022

die() { echo "$*" >&2; exit 1; }
usage="Usage: sudo bash install-steam-frame-bgscan.sh [--uninstall]"
(( $# <= 1 )) || die "$usage"
case ${1:-} in
    --help|-h) echo "$usage"; exit 0 ;;
    --uninstall|'') ;;
    *) die "$usage" ;;
esac
(( EUID == 0 )) || die "$usage"

name=moonlight-frame-bgscan
dir=/etc/$name
units=/etc/systemd/system
files=("$dir/guard.py" "$units/$name.socket" "$units/$name.service")
manifest=$dir/installed.sha256
runtime=/run/$name

# Fail closed on pre-existing paths or local changes, including when removing.
installed=false
if [[ -e $dir || -L $dir ]]; then
    [[ -d $dir && ! -L $dir && $(stat -c %u:%a "$dir") == 0:700 ]] ||
        die "Unexpected owner, mode or type for $dir"
    for file in "$manifest" "${files[@]}"; do
        [[ -f $file && ! -L $file && -O $file ]] || die "Unexpected or missing file: $file"
    done
    sha256sum "${files[@]}" | cmp -s - "$manifest" || die "Installed files were modified. Check $manifest"
    installed=true
else
    for file in "${files[@]}" "$runtime.sock"; do
        [[ ! -e $file && ! -L $file ]] || die "Refusing to overwrite $file"
    done
fi
if [[ -e $runtime || -L $runtime ]]; then
    [[ -d $runtime && ! -L $runtime && $(stat -c %u:%a "$runtime") == 0:700 ]] ||
        die "Unexpected owner, mode or type for $runtime"
fi

stop_guard() {
    # Stopping the socket and service together allows SIGTERM restoration
    # without a new client reactivating the old guard during the update.
    systemctl stop "$name.socket" "$name.service"
    if [[ -e $runtime/restore.json ]]; then
        systemctl start "$name.service"
        die "Wi-Fi restoration pending. Retry after checking journalctl -u $name.service"
    fi
}

if [[ ${1:-} == --uninstall ]]; then
    "$installed" || exit 0
    stop_guard
    systemctl disable "$name.socket"
    rm -- "${files[@]}" "$manifest"
    rmdir --ignore-fail-on-non-empty "$dir"
    systemctl daemon-reload
    echo "Removed the Steam Frame Wi-Fi scan guard."
    exit 0
fi

src=$(cd -- "$(dirname -- "$0")" && pwd -P)
if [[ ! -f $src/guard.py ]]; then
    src=$src/../packaging/steam-frame/bgscan
fi
for file in "${files[@]}"; do
    source_file=$src/${file##*/}
    [[ -s $source_file && -f $source_file && ! -L $source_file ]] || die "Missing or invalid file: $source_file"
done
id -u steamos >/dev/null || die "This installer requires the Steam Frame steamos account."
/usr/bin/python3 -I -B -c 'import dbus' || die "The system Python requires dbus-python."
/usr/bin/python3 -I -B -c 'import sys; compile(open(sys.argv[1], "rb").read(), sys.argv[1], "exec")' "$src/guard.py"

if "$installed"; then
    stop_guard
else
    install -d -o root -g root -m 0700 "$dir"
fi
for file in "${files[@]}"; do
    install -T -o root -g root -m 0644 "$src/${file##*/}" "$file"
done
sha256sum "${files[@]}" > "$manifest"
systemctl daemon-reload
systemctl enable --now "$name.socket"
echo "Steam Frame Wi-Fi scan guard installed. Enable it in Moonlight XR settings."
