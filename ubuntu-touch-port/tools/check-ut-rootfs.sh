#!/usr/bin/env bash
# Read-only preflight for a raw Ubuntu Touch ext4 image. Run on Linux.
set -euo pipefail
export LC_ALL=C
if [[ $# != 1 || ! -f $1 ]]; then
    echo "Usage: $0 RAW_ROOTFS.img" >&2
    exit 2
fi
image=$(realpath -- "$1")
for cmd in e2fsck debugfs readelf sha256sum stat; do command -v "$cmd" >/dev/null; done
size=$(stat -c %s "$image")
(( size <= 5 * 1024**3 )) || { echo 'Image exceeds NX627J system partition' >&2; exit 1; }
e2fsck -fn "$image"
read_fs() { debugfs -R "$1" "$image" 2>/dev/null; }
release=$(read_fs 'cat /usr/lib/os-release')
[[ $release == *'VARIANT_ID=touch'* && $release == *'VERSION_ID="24.04"'* ]]
printf '%s\n' "$release"
init=$(read_fs 'stat /sbin/init')
[[ $init == *'Fast link dest: "../lib/systemd/systemd"'* || $init == *'Fast link dest: "/lib/systemd/systemd"'* || $init == *'Fast link dest: "/usr/lib/systemd/systemd"'* ]]
for entry in /lib/systemd/systemd /lib/aarch64-linux-gnu/ld-linux-aarch64.so.1 /var/lib/lxc/android/android-rootfs.img; do
    info=$(read_fs "stat $entry")
    [[ $info == *'Type: regular'* ]] || { echo "Missing file: $entry" >&2; exit 1; }
done
systemd=$(mktemp)
trap 'rm -f -- "$systemd"' EXIT
debugfs -R "dump /lib/systemd/systemd $systemd" "$image" 2>/dev/null
header=$(readelf -h "$systemd")
segments=$(readelf -l "$systemd")
[[ $header == *ELF64* && $header == *AArch64* && $segments == *'/lib/ld-linux-aarch64.so.1]'* ]]
printf 'Raw bytes: %s\n' "$size"
sha256sum "$image"
echo 'Offline checks passed. This does not verify boot or Android vendor compatibility.'
