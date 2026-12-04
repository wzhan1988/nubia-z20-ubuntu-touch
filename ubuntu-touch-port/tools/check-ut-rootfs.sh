#!/usr/bin/env bash
# Read-only preflight for a raw Ubuntu Touch ext4 image. Run on Linux.
# --runtime executes a binary from the image as root; use only a trusted
# project image in the dedicated ARM64 build VM, not on the host.
set -euo pipefail
export LC_ALL=C
runtime=0
if [[ ${1:-} == --runtime ]]; then
    runtime=1
    shift
fi
if [[ $# != 1 || ! -f $1 ]]; then
    echo "Usage: $0 [--runtime] RAW_ROOTFS.img" >&2
    exit 2
fi
image=$(realpath -- "$1")
if (( runtime )) && [[ $(uname -m) != aarch64 || $EUID != 0 ]]; then
    echo 'Runtime test requires root in the ARM64 build VM' >&2
    exit 2
fi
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
if (( runtime )); then
    unshare --mount --propagation private --net bash -s -- "$image" <<'RUNTIME'
set -euo pipefail
root=$(mktemp -d)
cleanup() {
    if mountpoint -q "$root"; then umount -- "$root"; fi
    rmdir -- "$root"
}
trap cleanup EXIT
mount -t ext4 -o loop,ro,noload,nodev,nosuid "$1" "$root"
findmnt -no SOURCE,FSTYPE,OPTIONS --target "$root"
version=$(timeout 15 chroot "$root" /lib/systemd/systemd --version)
[[ $version =~ ^systemd\ [0-9]+ ]]
printf '%s\n' "$version"
RUNTIME
fi
echo 'Checks passed. This does not verify PID 1 startup or Android vendor compatibility.'
