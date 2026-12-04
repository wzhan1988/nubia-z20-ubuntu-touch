#!/usr/bin/env bash
# Run as root in the ARM64 build VM. Modify only a disposable copy of the rootfs.
set -euo pipefail
# Optional third argument: previously validated RAM-only archive, used for switch_root testing.
[[ ( $# == 2 || $# == 3 ) && $EUID == 0 && $(uname -m) == aarch64 ]] || exit 2
ramdisk=
if [[ $# == 3 ]]; then ramdisk=$(realpath -e "$3"); fi
base=$(realpath -e "$1")
out=$(realpath -e "$2")
[[ -d $out && -z $(ls -A "$out") ]]
unshare --mount --propagation private --net bash -s -- "$base" "$out" "$ramdisk" <<'TEST'
set -euo pipefail
base=$1 out=$2 ramdisk=$3
expected=eda62a07776bce59e05e2e77294a852b0054b46050e11c706d2a8d481c4654a6
printf '%s  %s\n' "$expected" "$base" | sha256sum --check --status
cp --reflink=auto --sparse=always "$base" "$out/root-test.img"
root=$(mktemp -d)
stage=
cleanup() {
    if mountpoint -q "$root"; then umount "$root"; fi
    rmdir "$root"
    if [[ -n $stage ]]; then
        for f in init bin/busybox dev/console dev/null; do
            [[ ! -e $stage/$f ]] || unlink "$stage/$f"
        done
        rmdir "$stage"/{bin,dev,proc,sys,run,newroot} "$stage"
    fi
}
trap cleanup EXIT
mount -o loop "$out/root-test.img" "$root"
# Shadow standard sysinit/basic targets and their packaged wants directories.
# The original D-Bus and journal units are used, but not the stock boot graph.
units=$root/etc/systemd/system
for t in sysinit basic; do
    install -m 0644 /dev/stdin "$units/$t.target" <<'UNIT'
[Unit]
Description=Isolated full-root test ordering point
DefaultDependencies=no
UNIT
    for dir in "$units/$t.target.wants" "$units/$t.target.requires"; do
        if [[ -d $dir && ! -L $dir ]]; then
            mv "$dir" "$root/var/${dir##*/}.pre-full-root-test"
        fi
        ln -sfnT /dev/null "$dir"
    done
done
# Distribution wants directories can still add jobs despite shadowed targets.
# Mask Android-specific hooks and display services in the disposable image.
for dir in "$root/usr/lib/systemd/system" "$units"; do
    for f in "$dir"/{lxc-android*,mount-android-*,mount-halium-overlay.*,lomiri*.service}; do
        [[ -e $f || -L $f ]] || continue
        ln -sfnT /dev/null "$units/${f##*/}"
    done
done
for name in lxc.service lxc@.service display-manager.service; do
    ln -sfnT /dev/null "$units/$name"
done
install -m 0644 /dev/stdin "$units/ut-full-root.target" <<'UNIT'
[Unit]
Description=Ubuntu Touch full-root acceptance
DefaultDependencies=no
Requires=ut-full-root-check.service
After=ut-full-root-check.service
UNIT
install -m 0644 /dev/stdin "$units/ut-full-root-check.service" <<'UNIT'
[Unit]
Description=Check PID 1, D-Bus and journal on full root
DefaultDependencies=no
Requires=dbus.service systemd-journald.service
After=dbus.service systemd-journald.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/ut-full-root-check
StandardOutput=tty
StandardError=tty
TTYPath=/dev/console
UNIT
install -D -m 0755 /dev/stdin "$root/usr/local/sbin/ut-full-root-check" <<'CHECK'
#!/bin/sh
set -eu
[ "$(readlink -f /proc/1/exe)" = /usr/lib/systemd/systemd ]
[ "$(findmnt -n -o FSTYPE /)" = ext4 ]
grep -qx VARIANT_ID=touch /usr/lib/os-release
if grep -qw ut_switch_root_test=1 /proc/cmdline; then
    grep -Fxq ext4=ro,noload /run/ut-switch-root-stage
    findmnt -n -o OPTIONS / | grep -Eq '(^|,)ro(,|$)'
fi
busctl --system --timeout=5 call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ListNames
for unit in lxc@android.service lxc-android.service display-manager.service lomiri.service; do
    case $(systemctl show -p ActiveState --value "$unit") in
        inactive|failed) ;;
        *) printf 'Unexpected unit state: %s\n' "$unit" >&2; exit 1 ;;
    esac
done
printf 'ut-full-root-journal-check\n' | systemd-cat -t ut-full-root-test
journalctl --sync
journalctl -b -t ut-full-root-test -o cat --no-pager | grep -Fx ut-full-root-journal-check
printf 'UT-FULL-ROOT-OK pid1=systemd fs=ext4 dbus=ok journal=ok\n'
CHECK
# Prevent unit generator output from adding unrelated hardware services.
for g in system-generators; do
    install -d "$root/etc/systemd/$g"
    for f in "$root/usr/lib/systemd/$g/"*; do
        [[ -e $f ]] && ln -sfnT /dev/null "$root/etc/systemd/$g/${f##*/}"
    done
done
umount "$root"
gzip -dc "/boot/vmlinuz-$(uname -r)" > "$out/qemu-kernel"
bootargs='root=/dev/vda rootfstype=ext4 rw console=ttyAMA0 init=/sbin/init systemd.unit=ut-full-root.target panic=-1'
initrd=()
if [[ -n $ramdisk ]]; then
    printf '%s  %s\n' 4db39b01aca44e2932cc35d9b6b777cfd37bd83b396e2333250adfcabed2ff24 "$ramdisk" | sha256sum --check --status
    stage=$(mktemp -d)
    mkdir -p "$stage"/{bin,dev,proc,sys,run,newroot}
    (cd "$stage"; gzip -dc "$ramdisk" | cpio -id --quiet bin/busybox)
    mknod -m 600 "$stage/dev/console" c 5 1
    mknod -m 666 "$stage/dev/null" c 1 3
    install -m 0755 /dev/stdin "$stage/init" <<'INIT'
#!/bin/busybox sh
B=/bin/busybox
fail() {
    printf 'UT-SWITCH-ROOT-FAIL stage=%s\n' "$1" >/dev/console
    while :; do "$B" sleep 60; done
}
"$B" mount -t proc proc /proc || fail proc
"$B" mount -t sysfs sysfs /sys || fail sysfs
"$B" mount -t devtmpfs devtmpfs /dev || fail devtmpfs
"$B" mount -t tmpfs tmpfs /run || fail run
n=0
while [ ! -b /dev/vda ] && [ "$n" -lt 10 ]; do
    "$B" sleep 1
    n=$((n+1))
done
[ -b /dev/vda ] || fail device
"$B" mount -t ext4 -o ro,noload /dev/vda /newroot || fail mount
"$B" grep -qx VARIANT_ID=touch /newroot/usr/lib/os-release || fail identity
[ -x /newroot/sbin/init ] || fail init
printf 'UT-SWITCH-ROOT-HANDOFF ext4=ro,noload\n' >/dev/console
printf 'ext4=ro,noload\n' >/run/ut-switch-root-stage
for fs in proc sys run dev; do
    "$B" mount -o move "/$fs" "/newroot/$fs" || fail "$fs-move"
done
exec "$B" switch_root /newroot /sbin/init
INIT
    (cd "$stage"; printf '%s\0' . init bin bin/busybox dev dev/console dev/null proc sys run newroot | cpio --quiet --null -o -H newc | gzip -n) > "$out/switch-root.cpio.gz"
    initrd=(-initrd "$out/switch-root.cpio.gz")
    bootargs='console=ttyAMA0 rdinit=/init systemd.unit=ut-full-root.target ut_switch_root_test=1 panic=-1'
fi
rc=0
timeout 35 qemu-system-aarch64 -M virt -cpu cortex-a57 -m 1024 -smp 2 \
    -nographic -nic none -no-reboot -kernel "$out/qemu-kernel" \
    -drive "if=none,id=root,format=raw,snapshot=on,file=$out/root-test.img" \
    -device virtio-blk-device,drive=root \
    "${initrd[@]}" -append "$bootargs" \
    < /dev/null > "$out/qemu.log" 2>&1 || rc=$?
unlink "$out/qemu-kernel"
[[ $rc == 0 || $rc == 124 ]]
printf '%s  %s\n' "$expected" "$base" | sha256sum --check --status
tr -d '\r' < "$out/qemu.log" | grep -Fx 'UT-FULL-ROOT-OK pid1=systemd fs=ext4 dbus=ok journal=ok'
TEST
