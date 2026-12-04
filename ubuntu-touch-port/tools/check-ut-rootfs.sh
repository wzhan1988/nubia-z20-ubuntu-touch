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
kernel_config=
if [[ ${1:-} == --kernel-config && $# -ge 2 ]]; then
    kernel_config=$2
    shift 2
fi
if [[ $# != 1 || ! -f $1 ]]; then
    echo "Usage: $0 [--runtime] [--kernel-config CONFIG] RAW_ROOTFS.img" >&2
    exit 2
fi
image=$(realpath -- "$1")
if [[ -n $kernel_config ]]; then
    [[ -r $kernel_config ]] || { echo 'Cannot read kernel config' >&2; exit 2; }
    missing=()
    # systemd v255 README: early userspace requirements, not a full UT/Halium config.
    for option in DEVTMPFS CGROUPS INOTIFY_USER SIGNALFD TIMERFD EPOLL UNIX SYSFS PROC_FS FHANDLE; do
        if ! grep -Fxq "CONFIG_${option}=y" "$kernel_config"; then
            missing+=("CONFIG_${option}=y")
        fi
    done
    if (( ${#missing[@]} )); then
        printf 'Missing built-in systemd prerequisite: %s\n' "${missing[@]}" >&2
        exit 1
    fi
    echo 'Kernel config: systemd v255 early built-in requirements present.'
    for option in CGROUP_PIDS OVERLAY_FS; do
        grep -Fxq "CONFIG_${option}=y" "$kernel_config" || printf 'Not built in (check before full UT/Halium): CONFIG_%s\n' "$option"
    done
fi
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
if command -v systemd-analyze >/dev/null; then
    timeout 30 systemd-analyze --root="$root" --man=no --generators=no verify emergency.target
    echo 'emergency.target: unit verification passed (no services started).'
fi
RUNTIME
fi
echo 'Checks passed. This does not verify PID 1 startup or Android vendor compatibility.'
