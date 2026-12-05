#!/usr/bin/env bash
# Build a RAM-only PID 1 test from the pinned UT rootfs and audited Halium BusyBox.
# Run as root in the dedicated ARM64 Linux build VM. No phone access.
set -euo pipefail
export LC_ALL=C
if [[ $# != 3 || $EUID != 0 || $(uname -m) != aarch64 ]]; then
    echo "Usage (ARM64 Linux, root): $0 ROOTFS.img HALIUM-RAMDISK.img OUTPUT.cpio.gz" >&2
    exit 2
fi
image=$(realpath -e "$1")
halium=$(realpath -e "$2")
out=$(realpath -m "$3")
[[ ! -e $out && ! -L $out && -d $(dirname "$out") ]]
[[ $(sha256sum "$image" | cut -d ' ' -f1) == eda62a07776bce59e05e2e77294a852b0054b46050e11c706d2a8d481c4654a6 ]]
[[ $(sha256sum "$halium" | cut -d ' ' -f1) == da1073d025e3ffca88b70463841509260e364771ce0733ed76a0b6eaf7eedc8e ]]
tools=$(dirname "$(realpath "$0")")
unshare --mount --propagation private --net bash -s -- "$image" "$halium" "$out" "$tools" "${USB_LINK_PROBE:-0}" "${UT_PREP_PROBE:-0}" <<'BUILD'
set -euo pipefail
umask 022
work=$(mktemp -d)
trap 'if mountpoint -q "$work/source"; then umount "$work/source"; fi; rm -r -- "$work"' EXIT
src=$work/source
root=$work/root
mkdir "$src" "$root"
mount -t ext4 -o loop,ro,noload,nodev,nosuid "$1" "$src"
mkdir -p "$root"/{bin,dev,proc,sys,run,tmp,var,root,usr/lib,etc/systemd/system}
chmod 1777 "$root/tmp"
ln -s /run "$root/var/run"
loader=/lib/ld-linux-aarch64.so.1
unitbin=/lib/systemd/systemd
executor=/usr/lib/systemd/systemd-executor
list=$(chroot "$src" "$loader" --list "$unitbin"; chroot "$src" "$loader" --list "$executor")
copy() { install -D -m "$2" "$src$1" "$root$1"; }
copy "$loader" 0755
copy "$unitbin" 0755
copy "$executor" 0755
copy /usr/lib/os-release 0644
ln -s /usr/lib/os-release "$root/etc/os-release"
while IFS= read -r lib; do [[ $lib == /* ]] && copy "$lib" 0755; done < <(printf '%s\n' "$list" | awk '{if ($2=="=>") print $3; else if ($1 ~ /^\//) print $1}')
chroot "$root" "$unitbin" --version
python3 - "$2" "$root/bin/busybox" "$4/build-nx627j-usb-probe.py" <<'PY'
import gzip, runpy, sys
from pathlib import Path
extract = runpy.run_path(sys.argv[3])['busybox_from']
p = Path(sys.argv[2]); p.write_bytes(extract(gzip.decompress(Path(sys.argv[1]).read_bytes()))); p.chmod(0o755)
PY
if [[ ${6:-0} == 1 ]]; then
    # Opt-in only: the default archive stays byte-identical, including /init.
    # The proven PID 1 check and RNDIS bind are left untouched; prep runs as an
    # ExecStartPost drop-in so a working tag exists before prep can hang.
    install -d "$root/android" "$root/var/lib/lxc/android" "$root/usr/bin" \
        "$root/etc/systemd/system/ut-ram-check.service.d"
    # The ramdisk has busybox but no applet links and no /bin/sh, so a script
    # with a #!/bin/sh shebang cannot even start.
    ln -sf busybox "$root/bin/sh"
    install -m 0644 "$4/ut-lxc-config.sample" "$root/var/lib/lxc/android/config"
    install -m 0755 "$4/ut-prepare-android-namespace.sh" "$root/usr/bin/ut-prepare-android-namespace.sh"
    install -m 0755 "$4/patch-ut-lxc-config.sh" "$root/usr/bin/patch-ut-lxc-config.sh"
    install -m 0755 "$4/ut-hwc-probe" "$root/usr/bin/ut-hwc-probe"
    install -m 0644 /dev/stdin \
        "$root/etc/systemd/system/ut-ram-check.service.d/zz-prep.conf" <<'DROPIN'
[Service]
ExecStartPost=/bin/ut-prep-run
DROPIN
    install -m 0755 /dev/stdin "$root/bin/ut-prep-run" <<'PREPRUN'
#!/bin/busybox sh
B=/bin/busybox
"$B" mkdir -p /run/bb
"$B" --install -s /run/bb 2>/dev/null || :
PATH=/run/bb:/usr/bin:/bin
export PATH
g=/sys/kernel/config/usb_gadget/ut_ram_pid1
settag() {
    [ -d "$g" ] || return 1
    u=$("$B" cat "$g/UDC" 2>/dev/null)
    [ -z "$u" ] || printf '\n' > "$g/UDC" 2>/dev/null || :
    printf '%s' "NX627J-UT-$1" > "$g/strings/0x409/product" 2>/dev/null || :
    printf '%s' "NX627J-UT-$1" > "$g/strings/0x409/serialnumber" 2>/dev/null || :
    [ -z "$u" ] || { "$B" sleep 1; printf '%s' "$u" > "$g/UDC" 2>/dev/null || :; }
}
settag PREP-RUN
if /usr/bin/ut-prepare-android-namespace.sh / > /run/prep.out 2>&1; then
    # Vendor is mounted now: prove the HWC2 HAL module can actually be opened,
    # not merely that the file exists. Bound by timeout so a hang still reports.
    if [ -x /usr/bin/ut-hwc-probe ]; then
        "$B" mkdir -p /android/data/local/tmp
        "$B" cp /usr/bin/ut-hwc-probe /android/data/local/tmp/ut-hwc-probe 2>/dev/null || :
        # No timeout(1) here: this ramdisk's busybox uses the old syntax and
        # cannot exec through it. Bound the run with a polled background job.
        res_file=/run/hwc.out
        LD_LIBRARY_PATH=/system/lib64:/system/apex/com.android.runtime/lib64/bionic:/vendor/lib64:/vendor/lib64/hw:/system/lib64/vndk-sp \
            "$B" chroot /android \
            /system/bin/bootstrap/linker64 /data/local/tmp/ut-hwc-probe > "$res_file" 2>&1 &
        hp=$!
        hn=0
        while "$B" kill -0 "$hp" 2>/dev/null && [ "$hn" -lt 25 ]; do
            "$B" sleep 1
            hn=$((hn + 1))
        done
        if "$B" kill -0 "$hp" 2>/dev/null; then
            "$B" kill -9 "$hp" 2>/dev/null
            hrc=124
        else
            wait "$hp"
            hrc=$?
        fi
        res=$("$B" cat "$res_file" 2>/dev/null)
        if [ "$hrc" -eq 0 ]; then
            settag PREP-OK-HWC-OK
        else
            r=$(printf '%s' "$res" | "$B" head -1 | "$B" tr -cd 'A-Za-z0-9' | "$B" cut -c1-20)
            # Empty output means the exec never reached printf; the exit code is
            # then the only evidence (126 perm, 127 not-found, 139 segv, ...).
            [ -z "$r" ] && r="rc$hrc"
            settag "PREP-OK-HWC-ERR-$r"
        fi
    else
        settag PREP-OK
    fi
else
    r=$("$B" sed -n 's/.*reason=\([a-z0-9-]*\).*/\1/p' /run/prep.out | "$B" tail -1)
    if [ -z "$r" ]; then
        r=$("$B" tail -1 /run/prep.out 2>/dev/null | "$B" tr -cd 'A-Za-z0-9' | "$B" cut -c1-24)
        [ -z "$r" ] && r=noout
    fi
    settag "PREP-FAIL-$r"
fi
"$B" cat /run/prep.out > /dev/console 2>/dev/null
PREPRUN
fi
if [[ ${UT_GFX_PROBE:-0} == 1 ]]; then
    # Display probe, appended only when asked for so default builds stay
    # byte-identical. Answers three questions with one boot: is fbdev registered,
    # is the DSI connector connected, is there a backlight node. If fbdev exists
    # the whole frame is filled white, which is the only end-to-end proof.
    cat >> "$root/bin/ut-prep-run" <<'GFXPROBE'
g=NOFB0
[ -c /dev/fb0 ] && g=FB0
d=noDSI
if "$B" ls /sys/class/drm/card0-DSI-*/status >/dev/null 2>&1; then
    for f in /sys/class/drm/card0-DSI-*/status; do
        [ "$("$B" cat "$f" 2>/dev/null)" = connected ] && d=DSIconn
    done
    [ "$d" = noDSI ] && d=DSIdis
fi
b=noBL
if "$B" ls /sys/class/backlight/*/brightness >/dev/null 2>&1; then
    b=BL
    for f in /sys/class/backlight/*/max_brightness; do
        m=$("$B" cat "$f" 2>/dev/null)
        t=${f%max_brightness}brightness
        [ -n "$m" ] && printf %s "$m" > "$t" 2>/dev/null || :
    done
fi
settag "PREP-OK-GFX-$g-$d-$b"
if [ "$g" = FB0 ]; then
    "$B" cat /dev/zero | "$B" tr "\000" "\377" | "$B" dd of=/dev/fb0 bs=1M count=16 2>/dev/null || :
    settag "PREP-OK-GFX-WHITE"
fi
GFXPROBE
fi
mknod -m 600 "$root/dev/console" c 5 1
mknod -m 666 "$root/dev/null" c 1 3
install -m 0755 /dev/stdin "$root/init" <<'INIT'
#!/bin/busybox sh
B=/bin/busybox
fail() {
    echo "NX627J-UT-RAM-INIT-FAIL: $1" >/dev/console
    while :; do "$B" sleep 60; done
}
"$B" mount -t proc proc /proc || fail proc
"$B" mount -t sysfs sysfs /sys || fail sysfs
"$B" mount -t devtmpfs devtmpfs /dev || fail devtmpfs
exec /lib/systemd/systemd --unit=ut-ram.target --log-target=console
INIT
install -m 0755 /dev/stdin "$root/bin/ut-ram-check" <<'CHECK'
#!/bin/busybox sh
B=/bin/busybox
p=$($B readlink /proc/1/exe) || exit 1
[ "$p" = /lib/systemd/systemd ] || exit 1
printf 'NX627J-UT-RAM-PID1-OK exe=%s\n' "$p"
# First-bind mode leaves the controller untouched until the NCM probe.
[ ! -f /etc/ut-ncm-first ] || exit 0
# Optional hardware secondary signal. No networking service is started.
"$B" mount -t configfs configfs /sys/kernel/config 2>/dev/null || :
g=/sys/kernel/config/usb_gadget/ut_ram_pid1
if "$B" mkdir "$g" 2>/dev/null; then
    cd "$g" || exit 1
    printf 0x0525 > idVendor && printf 0xa4a2 > idProduct &&
    "$B" mkdir -p strings/0x409 configs/c.1 functions/rndis.usb0 &&
    printf NX627J-UT-RAM-PID1-OK > strings/0x409/product &&
    printf NX627J-UT-RAM-PID1-OK > strings/0x409/serialnumber &&
    "$B" ln -s functions/rndis.usb0 configs/c.1/ || exit 1
    # DWC3 probes asynchronously: /sys/class/udc can still be empty when this
    # runs, and a single failed bind is permanent (the gadget then never
    # enumerates, which is indistinguishable from a kernel that never booted).
    # Evidence: the same image reports in 21 s on one boot and stays silent on
    # the next. Wait up to 30 s before giving up.
    i=0
    while [ "$i" -lt 30 ]; do
        for u in /sys/class/udc/*; do
            if [ -e "$u" ] && printf '%s' "${u##*/}" > UDC 2>/dev/null; then
                i=99
                break
            fi
        done
        [ "$i" = 99 ] && break
        "$B" sleep 1
        i=$((i + 1))
    done
fi
CHECK
install -m 0644 /dev/stdin "$root/etc/systemd/system/ut-ram.target" <<'UNIT'
[Unit]
Description=Ubuntu Touch RAM-only PID 1 acceptance
DefaultDependencies=no
Requires=ut-ram-check.service
After=ut-ram-check.service
UNIT
install -m 0644 /dev/stdin "$root/etc/systemd/system/ut-ram-check.service" <<'UNIT'
[Unit]
Description=Assert Ubuntu Touch systemd is PID 1
DefaultDependencies=no

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/ut-ram-check
StandardOutput=tty
StandardError=tty
TTYPath=/dev/console
UNIT
if [[ ${UT_PSTORE_PROBE:-0} == 1 ]]; then
    # Independent unit, opt-in only. The proven ut-prep-run is left untouched so
    # that "the log channel works" and "the previous change was fine" stay
    # separable. Reads the kernel log the boot chain kept in ramoops and streams
    # it through the USB product string, 14 characters per tag.
    install -m 0755 /dev/stdin "$root/bin/ut-pstore-report" <<'PSTORE'
#!/bin/busybox sh
B=/bin/busybox
"$B" mkdir -p /run/bb
"$B" --install -s /run/bb 2>/dev/null || :
PATH=/run/bb:/usr/bin:/bin
export PATH
g=/sys/kernel/config/usb_gadget/ut_ram_pid1
settag() {
    [ -d "$g" ] || return 1
    u=$("$B" cat "$g/UDC" 2>/dev/null)
    [ -z "$u" ] || printf '\n' > "$g/UDC" 2>/dev/null || :
    printf '%s' "NX627J-UT-$1" > "$g/strings/0x409/product" 2>/dev/null || :
    printf '%s' "NX627J-UT-$1" > "$g/strings/0x409/serialnumber" 2>/dev/null || :
    [ -z "$u" ] || { "$B" sleep 1; printf '%s' "$u" > "$g/UDC" 2>/dev/null || :; }
}
"$B" sleep 20
if "$B" ls /sys/fs/pstore/console-ramoops* >/dev/null 2>&1; then
    "$B" cat /sys/fs/pstore/console-ramoops* 2>/dev/null | "$B" tail -c 500 | "$B" tr -cd "A-Za-z0-9" > /run/pst.txt
    n=0
    while [ "$n" -lt 36 ]; do
        c=$("$B" cut -c$((n * 14 + 1))-$((n * 14 + 14)) /run/pst.txt)
        [ -n "$c" ] || break
        settag "L$n-$c"
        "$B" sleep 2
        n=$((n + 1))
    done
    settag "PSTORE-$n"
else
    settag "PSTORE-none"
fi
PSTORE
    install -m 0644 /dev/stdin "$root/etc/systemd/system/ut-pstore-report.service" <<'UNIT'
[Unit]
Description=Stream the previous boot kernel log from pstore
DefaultDependencies=no
After=ut-ram-check.service
Requires=ut-ram-check.service

[Service]
Type=oneshot
ExecStart=/bin/ut-pstore-report
StandardOutput=tty
StandardError=tty
TTYPath=/dev/console
UNIT
    install -d "$root/etc/systemd/system/ut-ram.target.wants"
    ln -sf /etc/systemd/system/ut-pstore-report.service \
        "$root/etc/systemd/system/ut-ram.target.wants/ut-pstore-report.service"
fi
if [[ $5 == ffs || $5 == ffs-stream || $5 == ffs-root || $5 == ffs-root-binder || $5 == ffs-ufs-status ]]; then
    # Keep the default archive byte-identical. Change only the opt-in path.
    sed -i '/^# Optional hardware secondary signal/i\
if /bin/ut-ffs-start; then exit 0; fi\n\
printf "NX627J-UT-FFS-FAILED; trying baseline\\\\n"' "$root/bin/ut-ram-check"
    flags=() libs=()
    if [[ $5 != ffs ]]; then
        flags=(-DUT_STREAM)
        libs=(-lcrypto -ldl -pthread)
        touch "$root/etc/ut-ffs-stream"
    fi
    if [[ $5 == ffs-ufs-status ]]; then
        install -m 0755 /dev/stdin "$root/bin/ut-ufs-status" <<'STATUS'
#!/bin/busybox sh
# Optional paths allow isolated fixtures. Production reads proc/sys only.
cmd=${1:-/proc/cmdline}
blocks=${2:-/sys/block}
fs=${3:-/sys/bus/platform/devices}
param=UNKNOWN
if IFS= read -r line < "$cmd"; then
    param=MISSING
    case " $line " in
        *' initcall_blacklist=msm_drm_register,ufs_qcom_pltform_init '*) param=EXACT ;;
    esac
fi
blk=UNKNOWN
if [ -d "$blocks" ]; then
    blk=NO
    for d in "$blocks"/*; do
        [ -e "$d" ] || continue
        case "${d##*/}" in loop[0-9]*|ram[0-9]*|zram[0-9]*) ;; *) blk=YES ;; esac
    done
fi
ufs=UNKNOWN
if [ -d "$fs" ]; then
    ufs=ABSENT
    for d in "$fs"/*.ufshc; do
        [ -d "$d" ] || continue
        [ "$ufs" = BOUND ] || ufs=UNBOUND
        [ ! -L "$d/driver" ] || ufs=BOUND
    done
fi
printf 'NX627J-UT-UFS-CMD-%s-BLK-%s-UFS-%s\n' "$param" "$blk" "$ufs"
STATUS
    fi
    if [[ $5 == ffs-root || $5 == ffs-root-binder ]]; then
        flags+=(-DUT_ROOT -DUT_DIAG)
        if [[ $5 == ffs-root-binder ]]; then
            gcc -static -O2 -Wall -Wextra -Werror -x c - -o "$root/bin/ut-binder-device-check" <<'DEVICE'
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

int main(void)
{
    struct stat st;
    if (stat("/dev/ut-denied-zero", &st) || !S_ISCHR(st.st_mode) ||
        st.st_rdev != makedev(1, 5)) {
        fputs("BINDER-FAIL device canary missing or incorrect\n", stderr);
        return 1;
    }
    int fd = open("/dev/ut-denied-zero", O_RDONLY | O_CLOEXEC);
    if (fd >= 0 || errno != EPERM) {
        fputs("BINDER-FAIL device canary open did not return EPERM\n", stderr);
        return 1;
    }
    fd = open("/dev/null", O_RDWR | O_CLOEXEC);
    if (fd < 0 || close(fd)) {
        fputs("BINDER-FAIL allowed /dev/null not usable\n", stderr);
        return 1;
    }
    puts("NX627J-UT-BINDER-DEVICE-POLICY-OK zero=EPERM null=OK");
    return 0;
}
DEVICE
            install -m 0755 /dev/stdin "$root/bin/ut-binder-check" <<'BINDER'
#!/bin/sh
set -eu
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 077
for disk in /sys/block/*; do
    case "${disk##*/}" in loop[0-9]*|ram[0-9]*|zram[0-9]*) ;; *) echo 'BINDER-FAIL physical block device'; exit 1 ;; esac
done
[ -c /dev/binder ] || { echo 'BINDER-FAIL no native /dev/binder'; exit 1; }
[ -c /dev/zero ] || { echo 'BINDER-FAIL no device denial canary'; exit 1; }
p=/run/ut-binder
mkdir -m 0700 "$p"
mkdir -p "$p/root" "$p/apex/com.android.runtime" "$p/lxc" "$p/devices"
# 4.14 has the legacy devices controller, not the cgroup v2 device program type.
# Apply a v1 allowlist to a parent before starting LXC; no unfiltered fallback.
cleanup() {
    [ ! -d "$p/devices/probe" ] || rmdir "$p/devices/probe"
    if mountpoint -q "$p/devices"; then umount "$p/devices"; fi
    if mountpoint -q "$p/apex/com.android.runtime"; then umount "$p/apex/com.android.runtime"; fi
    if mountpoint -q "$p/root"; then umount -d "$p/root"; fi
}
trap cleanup EXIT
mount -t cgroup -o devices,nosuid,nodev,noexec none "$p/devices"
mkdir "$p/devices/probe"
cg=$p/devices/probe
printf 'a\n' >"$cg/devices.deny"
for dev in /dev/null /dev/binder; do
    hex=$(stat -c '%t:%T' "$dev")
    printf 'c %d:%d rw\n' "0x${hex%:*}" "0x${hex#*:}" >"$cg/devices.allow"
done
printf 'device_policy=v1-deny-all-except-null-and-binder\n'
cat "$cg/devices.list"
img=/var/lib/lxc/android/android-rootfs.img
printf '%s  %s\n' fb872053f8a78035a69f654dfe9c1ed200a6247791465e5d8c8968b4683315a2 "$img" | sha256sum -c
mount -t ext4 -o loop,ro,noload "$img" "$p/root"
mount --bind "$p/root/system/apex/com.android.runtime" "$p/apex/com.android.runtime"
mount -o remount,bind,ro "$p/apex/com.android.runtime"
cat >"$p/apply-device-policy" <<'HOOK'
#!/bin/sh
set -eu
case ${LXC_PID:-} in ''|0|1|*[!0-9]*) exit 1 ;; esac
printf '%s\n' "$LXC_PID" >/run/ut-binder/devices/probe/cgroup.procs
HOOK
chmod 0700 "$p/apply-device-policy"
cat >"$p/config" <<'CFG'
lxc.rootfs.path = dir:/run/ut-binder/root
lxc.net.0.type = empty
lxc.apparmor.profile = unchanged
lxc.console.path = none
lxc.pty.max = 0
lxc.autodev = 0
lxc.cap.keep = kill
lxc.hook.version = 1
lxc.hook.start-host = /run/ut-binder/apply-device-policy
lxc.mount.entry = tmpfs dev tmpfs rw,nosuid,size=8m 0 0
lxc.mount.entry = /run/ut-binder-busybox dev/busybox none bind,ro,create=file 0 0
lxc.mount.entry = /run/ut-binder-device-check dev/ut-device-check none bind,ro,create=file 0 0
lxc.mount.entry = /dev/null dev/null none bind,create=file 0 0
lxc.mount.entry = /dev/binder dev/binder none bind,create=file 0 0
lxc.mount.entry = /dev/zero dev/ut-denied-zero none bind,ro,create=file 0 0
lxc.mount.entry = /run/ut-binder/apex apex none rbind,ro 0 0
lxc.mount.entry = tmpfs data tmpfs rw,nosuid,nodev,noexec,size=8m 0 0
lxc.mount.auto = proc:mixed
CFG
rc=0
timeout -k 3 22 lxc-start -P "$p/lxc" -n ut-binder -f "$p/config" -F -- /dev/busybox sh -ec '
/dev/ut-device-check
export LD_LIBRARY_PATH=/system/lib64:/apex/com.android.runtime/lib64/bionic
/system/bin/servicemanager & m=$!
trap "kill $m 2>/dev/null || :; wait $m 2>/dev/null || :" EXIT
for try in 1 2 3 4 5; do
    kill -0 "$m" || exit 1
    if /system/bin/service list >/data/list 2>/data/error &&
        /dev/busybox grep -Fq "manager: [android.os.IServiceManager]" /data/list; then
        /dev/busybox cat /data/list
        /system/bin/service check ut.diagnostic.nonexistent >/data/check
        /dev/busybox cat /data/check
        /dev/busybox grep -Fxq "Service ut.diagnostic.nonexistent: not found" /data/check
        kill -0 "$m"
        echo NX627J-UT-BINDER-IPC-OK
        exit 0
    fi
    /dev/busybox sleep 1
done
/dev/busybox cat /data/error >&2
exit 1' >"$p/probe.log" 2>&1 || rc=$?
cat "$p/probe.log"
[ "$rc" -eq 0 ]
grep -Fxq 'NX627J-UT-BINDER-DEVICE-POLICY-OK zero=EPERM null=OK' "$p/probe.log"
grep -Fxq NX627J-UT-BINDER-IPC-OK "$p/probe.log"
BINDER
        fi
        touch "$root/etc/ut-ffs-root"
        sed -i '/^exec \/lib\/systemd\/systemd/i exec /bin/ut-root-handoff' "$root/init"
        install -m 0755 /dev/stdin "$root/bin/ut-root-handoff" <<'ROOT'
#!/bin/busybox sh
B=/bin/busybox
fail() {
    printf 'NX627J-UT-ROOT-FAIL stage=%s\n' "$1" >/dev/console
    while :; do "$B" sleep 60; done
}
"$B" grep -qw 'initcall_blacklist=msm_drm_register,ufs_qcom_pltform_init' /proc/cmdline || fail storage-guard
# Refuse to run if any physical storage has been registered.
for disk in /sys/block/*; do
    case "${disk##*/}" in loop[0-9]*|ram[0-9]*|zram[0-9]*) ;; *) fail storage ;; esac
done
"$B" mount -t tmpfs -o size=1g,mode=0755 tmpfs /run || fail tmpfs
"$B" mkdir -p /run/ut-image /newroot || fail dirs
/bin/ut-ffs-start || fail usb
n=0
while [ ! -f /run/ut-image/verified ] && [ "$n" -lt 600 ]; do
    "$B" sleep 1
    n=$((n+1))
done
[ -f /run/ut-image/verified ] || fail transfer
"$B" losetup -r /dev/loop0 /run/ut-image/verified || fail loop
"$B" mount -t squashfs -o ro /dev/loop0 /newroot || fail mount
"$B" grep -qx VARIANT_ID=touch /newroot/usr/lib/os-release || fail identity
"$B" rm /run/ut-image/root.squashfs /run/ut-image/verified || fail unlink
printf 'squashfs=verified,ro\n' >/run/ut-stream-root-stage || fail marker
if [ -x /bin/ut-binder-check ]; then
    "$B" cp /bin/ut-binder-check /run/ut-binder-check || fail binder-script
    "$B" cp /bin/ut-binder-device-check /run/ut-binder-device-check || fail binder-device-check
    "$B" cp /bin/busybox /run/ut-binder-busybox || fail binder-busybox
fi
"$B" mkdir -p /run/systemd/system/ut-full-root-check.service.d || fail unit
# The original acceptance check must succeed before it emits the USB reply.
"$B" cat >/run/ut-root-report <<'REPORT'
#!/bin/sh
set -eu
umask 077
{
    printf 'pid1='; readlink /proc/1/exe
    grep -E '^(PRETTY_NAME|VARIANT_ID)=' /usr/lib/os-release
} >/run/ut-diag-runtime
{
    uname -srvm
    cat /proc/cmdline
} >/run/ut-diag-kernel
{
    findmnt -n -o SOURCE,FSTYPE,OPTIONS /
    printf 'block devices:\n'; ls /sys/block
} >/run/ut-diag-storage
{
    for unit in lxc@android.service lxc-android.service display-manager.service lomiri.service; do
        printf '%s: ' "$unit"; systemctl show -p ActiveState --value "$unit" || true
    done
} >/run/ut-diag-halium
if [ -x /run/ut-binder-check ]; then
    if /bin/sh /run/ut-binder-check >/run/ut-binder-result 2>&1; then
        printf 'binder_check=passed\n' >>/run/ut-diag-halium
    else
        printf 'binder_check=failed\n' >>/run/ut-diag-halium
    fi
    tail -c 3000 /run/ut-binder-result >>/run/ut-diag-halium
fi
# Optional result from this boot's trusted launcher; never infer IPC from root OK.
init_binder=not-run
if [ -f /run/ut-init-binder.status ] && [ ! -L /run/ut-init-binder.status ]; then
    case $(cat /run/ut-init-binder.status) in
        init_binder=passed) init_binder=passed ;;
        init_binder=timeout) init_binder=timeout ;;
        init_binder=instance-ended) init_binder=instance-ended ;;
        *) init_binder=failed ;;
    esac
fi
printf 'init_binder=%s\n' "$init_binder" >>/run/ut-diag-halium
printf 'NX627J-UT-FULL-ROOT-OK\n' >/run/ut-root-result.tmp
mv /run/ut-root-result.tmp /run/ut-root-result
REPORT
printf '%s\n' '[Service]' 'ExecStartPost=/bin/sh /run/ut-root-report' >/run/systemd/system/ut-full-root-check.service.d/usb.conf || fail unit
for fs in proc sys run dev; do
    "$B" mount -o move "/$fs" "/newroot/$fs" || fail "move-$fs"
done
exec "$B" switch_root /newroot /sbin/init
ROOT
    fi
    gcc -static -O2 -Wall -Wextra -Werror "${flags[@]}" "$4/ut-ffs-echo.c" -o "$root/bin/ut-ffs-echo" "${libs[@]}"
    install -m 0755 /dev/stdin "$root/bin/ut-ffs-start" <<'FFS'
#!/bin/busybox sh
B=/bin/busybox
"$B" mount -t configfs configfs /sys/kernel/config || [ -d /sys/kernel/config/usb_gadget ] || exit 1
udc=
for u in /sys/class/udc/*; do
    [ -e "$u" ] || continue
    [ -z "$udc" ] || exit 1
    udc=${u##*/}
done
[ -n "$udc" ] || exit 1
g=/sys/kernel/config/usb_gadget/ut_ffs
stage=CREATE
pid=
cleanup() {
    rc=$1
    if [ "$rc" -ne 0 ]; then
        printf 'NX627J-UT-FFS-FAIL stage=%s\n' "$stage"
        [ -z "$pid" ] || kill "$pid" 2>/dev/null || :
    fi
}
trap 'cleanup "$?"' EXIT
"$B" mkdir "$g" && cd "$g" || exit 1
printf 0x0525 > idVendor && printf 0xa4a3 > idProduct &&
"$B" mkdir -p strings/0x409 configs/c.1 functions/ffs.utprobe /dev/ut-ffs || exit 1
tag=NX627J-UT-PID1-FFS
[ ! -f /etc/ut-ffs-stream ] || tag=NX627J-UT-FFS-STREAM
[ ! -f /etc/ut-ffs-root ] || tag=NX627J-UT-FFS-ROOT
product=$tag
if [ -x /bin/ut-ufs-status ]; then
    product=$(/bin/ut-ufs-status) || exit 1
    printf '%s\n' "$product"
fi
printf '%s' "$product" > strings/0x409/product &&
printf '%s' "$tag" > strings/0x409/serialnumber || exit 1
stage=MOUNT
"$B" mount -t functionfs utprobe /dev/ut-ffs || exit 1
/bin/ut-ffs-echo &
pid=$!
stage=DESCRIPTORS
n=0
while [ ! -f /run/ut-ffs-ready ] && [ "$n" -lt 8 ]; do
    kill -0 "$pid" 2>/dev/null || exit 1
    "$B" sleep 1
    n=$((n+1))
done
[ -f /run/ut-ffs-ready ] && kill -0 "$pid" 2>/dev/null || exit 1
stage=LINK
"$B" ln -s functions/ffs.utprobe configs/c.1/ || exit 1
stage=BIND
printf '%s\n' "$udc" > UDC || exit 1
printf 'NX627J-UT-FFS-BOUND\n'
FFS
fi
if [[ $5 == 1 || $5 == first ]]; then
    if [[ $5 == first ]]; then touch "$root/etc/ut-ncm-first"; fi
    gcc -static -O2 -Wall -Wextra -Werror "$4/ut-usb-echo.c" -o "$root/bin/ut-usb-echo"
    mkdir -p "$root/etc/systemd/system/ut-ram-check.service.d"
    install -m 0644 /dev/stdin "$root/etc/systemd/system/ut-ram-check.service.d/ncm.conf" <<'UNIT'
[Service]
ExecStartPost=/bin/ut-ncm-check
TimeoutStartSec=5min
UNIT
    install -m 0755 /dev/stdin "$root/bin/ut-ncm-check" <<'NCM'
#!/bin/busybox sh
B=/bin/busybox
base=/sys/kernel/config/usb_gadget/ut_ram_pid1
first=0
if [ -f /etc/ut-ncm-first ]; then
    first=1
    "$B" mount -t configfs configfs /sys/kernel/config || exit 1
    udc=
    for u in /sys/class/udc/*; do
        [ -e "$u" ] || continue
        [ -z "$udc" ] || exit 1
        udc=${u##*/}
    done
else
    udc=$("$B" cat "$base/UDC") || exit 1
    "$B" sleep 20
fi
[ -n "$udc" ] || exit 1
g=/sys/kernel/config/usb_gadget/ut_usb_link
stage=CREATE
restore() {
    rc=$1
    printf 'UT NCM: stage=%s rc=%s\n' "$stage" "$rc" >/dev/console
    # Keep the link available for inspection without a second UDC transition.
    [ "$first" = 0 ] || return 0
    if [ -e "$g/UDC" ] && [ -n "$("$B" cat "$g/UDC")" ]; then
        printf '\n' > "$g/UDC" || return 1
    fi
    if [ -n "$("$B" cat "$base/UDC")" ]; then
        printf '\n' > "$base/UDC" || return 1
    fi
    tag=NX627J-UT-PID1-NCM-${stage}-${rc}
    [ -f /run/ut-prep-tag ] && tag="$tag-$(cat /run/ut-prep-tag)"
    printf '%s' "$tag" > "$base/strings/0x409/product" &&
    printf '%s' "$tag" > "$base/strings/0x409/serialnumber" &&
    printf '%s\n' "$udc" > "$base/UDC"
}
trap 'restore "$?"' EXIT
"$B" mkdir "$g" && cd "$g" || exit 1
stage=DESCRIPTORS
printf 0x0525 > idVendor && printf 0xa4a1 > idProduct &&
"$B" mkdir -p strings/0x409 configs/c.1 &&
printf NX627J-UT-NCM > strings/0x409/product &&
printf NX627J-UT-NCM > strings/0x409/serialnumber || exit 1
stage=FUNCTION
"$B" mkdir functions/ncm.usb0 || exit 1
# This vendor kernel creates the NCM netdev at bind time; pre-bind MAC
# writes return ENODEV. Let the kernel assign its default addresses.
stage=LINK
"$B" ln -s functions/ncm.usb0 configs/c.1/ || exit 1
if [ "$first" = 0 ]; then
    stage=UNBIND
    printf '\n' > "$base/UDC" || exit 1
fi
stage=BIND
printf '%s\n' "$udc" > UDC || exit 1
stage=IFACE
n=0
while [ "$n" -lt 10 ]; do
    iface=$("$B" cat functions/ncm.usb0/ifname 2>/dev/null)
    if [ -n "$iface" ]; then
        stage=IP
        "$B" ifconfig "$iface" 192.168.247.2 netmask 255.255.255.252 up || exit 1
        stage=ECHO
        /bin/ut-usb-echo
        exit $?
    fi
    n=$((n+1))
    "$B" sleep 1
done
exit 1
NCM
fi
find "$root" -exec touch -h -d @0 {} +
(cd "$root"; find . -print0 | sort -z | cpio --quiet --null --reproducible -o -H newc --owner=0:0 | gzip -n -9) > "$work/ramdisk.gz"
# Write only after the full archive is available, and never overwrite a result.
(set -o noclobber; cp --no-clobber "$work/ramdisk.gz" "$3")
cmp "$work/ramdisk.gz" "$3"
sha256sum "$3"
BUILD
