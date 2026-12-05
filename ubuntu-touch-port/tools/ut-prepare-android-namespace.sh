#!/bin/sh
# Prepare the Android namespace pieces Ubuntu Touch expects but cannot create
# itself on NX627J: a populated read-only /android/vendor and a firmware path
# for the GPU.
#
# Run as root during early boot (before lxc-android-config). Every step prints a
# machine-readable marker so a device test has an unambiguous verdict.
#
# Usage: ut-prepare-android-namespace.sh [root-dir]
#   root-dir  defaults to / (the mounted Ubuntu Touch root)
# Environment:
#   UT_VENDOR_SRC  override the vendor source (test hook, e.g. an image file)
set -eu

root=${1:-/}
root=${root%/}
say() { printf '%s\n' "$*"; }
fail() { say "$*"; exit 1; }

# busybox has no mountpoint(1); the initramfs only ships busybox.
is_mountpoint() {
    awk -v p="$1" '$2 == p { found = 1 } END { exit !found }' /proc/mounts
}

android=$root/android
vendor=$android/vendor

[ -d "$android" ] || fail "UT-PREP-VENDOR-FAIL reason=no-android-dir path=$android"

# --- 1. vendor ------------------------------------------------------------
if is_mountpoint "$vendor" && [ "$(ls -A "$vendor" 2>/dev/null | wc -l)" -gt 0 ]; then
    say "UT-PREP-VENDOR-SKIP reason=already-mounted"
else
    src=${UT_VENDOR_SRC:-}
    if [ -z "$src" ]; then
        # /dev/block/*/by-name links are created by Android ueventd, so they do
        # not exist when the Linux side boots alone. The kernel does publish the
        # partition name in sysfs, which is what actually identifies vendor here.
        for u in /sys/class/block/*/uevent; do
            [ -f "$u" ] || continue
            awk -F= '$1 == "PARTNAME" && $2 == "vendor" { found = 1 } END { exit !found }' "$u" || continue
            cand=/dev/$(basename "$(dirname "$u")")
            if [ -e "$cand" ]; then src=$cand; break; fi
        done
        if [ -z "$src" ]; then
            for c in /dev/block/platform/*/by-name/vendor \
                     /dev/block/by-name/vendor \
                     /dev/block/bootdevice/by-name/vendor \
                     /dev/disk/by-partlabel/vendor \
                     "$root/var/lib/lxc/android/vendor.img" \
                     "$root/userdata/vendor.img"; do
                if [ -e "$c" ]; then src=$c; break; fi
            done
        fi
    fi
    [ -n "$src" ] || fail "UT-PREP-VENDOR-FAIL reason=no-source"
    say "UT-PREP-VENDOR-SRC=$src"

    mkdir -p "$vendor"
    if ! mount -o ro "$src" "$vendor" 2>/dev/null; then
        mount -t ext4 -o ro,noload "$src" "$vendor" 2>/dev/null ||
            fail "UT-PREP-VENDOR-FAIL reason=mount-error src=$src"
    fi
fi

# Guard against the empty stub shipped inside android-rootfs.img.
entries=$(ls -A "$vendor" | wc -l)
[ "$entries" -ge 10 ] || fail "UT-PREP-VENDOR-FAIL reason=stub-or-empty entries=$entries"
[ -f "$vendor/build.prop" ] || fail "UT-PREP-VENDOR-FAIL reason=missing-build-prop"
[ -f "$vendor/lib64/hw/hwcomposer.msmnile.so" ] ||
    fail "UT-PREP-VENDOR-FAIL reason=missing-hwcomposer"
[ -f "$vendor/etc/init/android.hardware.graphics.composer@2.4-service.rc" ] ||
    fail "UT-PREP-VENDOR-FAIL reason=missing-composer-rc"
awk -v v="$vendor" '$2 == v { found = 1; if ($4 ~ /(^|,)ro(,|$)/) ro = 1 } END { exit !(found && ro) }' /proc/mounts ||
    fail "UT-PREP-VENDOR-FAIL reason=not-read-only"
say "UT-PREP-VENDOR-OK entries=$entries ro=yes"

# --- 2. system ------------------------------------------------------------
# The Linux side needs /android/system for libhwc2/libhardware/bionic, otherwise
# chroot + linker64 and the whole Mir/hybris path cannot resolve anything.
if [ -f "$android/system/build.prop" ]; then
    say "UT-PREP-SYSTEM-SKIP reason=already-present"
else
    ssrc=${UT_SYSTEM_SRC:-}
    if [ -z "$ssrc" ]; then
        for u in /sys/class/block/*/uevent; do
            [ -f "$u" ] || continue
            awk -F= '$1 == "PARTNAME" && $2 == "system" { found = 1 } END { exit !found }' "$u" || continue
            cand=/dev/$(basename "$(dirname "$u")")
            if [ -e "$cand" ]; then ssrc=$cand; break; fi
        done
    fi
    if [ -z "$ssrc" ]; then
        for c in "$root/var/lib/lxc/android/system.img" \
                 /dev/block/by-name/system \
                 /dev/block/bootdevice/by-name/system; do
            if [ -e "$c" ]; then ssrc=$c; break; fi
        done
    fi
    [ -n "$ssrc" ] || fail "UT-PREP-SYSTEM-FAIL reason=no-source"
    say "UT-PREP-SYSTEM-SRC=$ssrc"

    # system.img is system-as-root: the partition holds /system as a subdir.
    mkdir -p "$android/.sys"
    if is_mountpoint "$android/.sys"; then
        say "UT-PREP-SYSTEM-SKIP reason=staging-already-mounted"
    elif ! mount -o ro "$ssrc" "$android/.sys" 2>/dev/null; then
        mount -t ext4 -o ro,noload "$ssrc" "$android/.sys" 2>/dev/null ||
            fail "UT-PREP-SYSTEM-FAIL reason=mount-error src=$ssrc"
    fi

    mkdir -p "$android/system"
    inner=$android/.sys/system
    if [ -d "$inner" ]; then
        mount --bind "$inner" "$android/system" || fail "UT-PREP-SYSTEM-FAIL reason=bind-error"
        if [ -d "$android/.sys/apex" ] && ! is_mountpoint "$android/apex"; then
            mkdir -p "$android/apex"
            mount --bind "$android/.sys/apex" "$android/apex" 2>/dev/null || :
        fi
    else
        mount --bind "$android/.sys" "$android/system" || fail "UT-PREP-SYSTEM-FAIL reason=bind-error"
    fi
    [ -f "$android/system/build.prop" ] || fail "UT-PREP-SYSTEM-FAIL reason=missing-build-prop"
    [ -x "$android/system/bin/bootstrap/linker64" ] ||
        fail "UT-PREP-SYSTEM-FAIL reason=missing-linker64"
    say "UT-PREP-SYSTEM-OK src=$ssrc"
fi

# --- 3. GPU firmware path -------------------------------------------------
# Stock init links /vendor/firmware_mnt to /firmware; the kernel only looks in
# /lib/firmware here, so publish the vendor firmware blobs instead.
fw_src=$vendor/firmware
fw_dst=$root/lib/firmware
if [ ! -d "$fw_src" ]; then
    say "UT-PREP-FW-SKIP reason=no-vendor-firmware"
elif is_mountpoint "$fw_dst"; then
    say "UT-PREP-FW-SKIP reason=already-mounted"
else
    mkdir -p "$fw_dst"
    mount --bind "$fw_src" "$fw_dst" || fail "UT-PREP-FW-FAIL reason=bind-error"
    if [ -e "$root/firmware" ] && [ ! -e "$root/firmware/a640_gmu.bin" ]; then
        say "UT-PREP-FW-WARN reason=firmware-symlink-not-replaced"
    fi
    [ -f "$fw_dst/a640_gmu.bin" ] || fail "UT-PREP-FW-FAIL reason=no-a640-firmware"
    say "UT-PREP-FW-OK source=$fw_src target=$fw_dst"
fi

# --- 4. container binder entry --------------------------------------------
cfg=$root/var/lib/lxc/android/config
if [ -f "$cfg" ]; then
    here=$(dirname "$0")
    sh "$here/patch-ut-lxc-config.sh" "$root" >/dev/null ||
        fail "UT-PREP-BINDER-FAIL reason=patch-error"
    say "UT-PREP-BINDER-OK config=$cfg"
else
    say "UT-PREP-BINDER-SKIP reason=no-container-config"
fi

say "UT-PREP-OK vendor=$entries"
