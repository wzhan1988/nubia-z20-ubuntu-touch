#!/usr/bin/env bash
# Run as root in the ARM64 build VM. Modify only a disposable copy of the rootfs.
set -euo pipefail
# Optional third argument: validated RAM-only archive, used for switch_root testing.
# Optional fourth argument: stream-squashfs, exercising a RAM-backed, verified stream.
[[ ( $# == 2 || $# == 3 || $# == 4 ) && $EUID == 0 && $(uname -m) == aarch64 ]] || exit 2
ramdisk=
mode=${4:-ext4}
[[ $# != 4 || $mode == stream-squashfs ]] || exit 2
if [[ $# -ge 3 ]]; then ramdisk=$(realpath -e "$3"); fi
base=$(realpath -e "$1")
out=$(realpath -e "$2")
[[ -d $out && -z $(ls -A "$out") ]]
unshare --mount --propagation private --net bash -s -- "$base" "$out" "$ramdisk" "$mode" <<'TEST'
set -euo pipefail
base=$1 out=$2 ramdisk=$3 mode=$4
stream_hash= stream_size=
if [[ $mode == stream-squashfs ]]; then
    command -v mksquashfs >/dev/null
fi
expected=eda62a07776bce59e05e2e77294a852b0054b46050e11c706d2a8d481c4654a6
printf '%s  %s\n' "$expected" "$base" | sha256sum --check --status
cp --reflink=auto --sparse=always "$base" "$out/root-test.img"
root=$(mktemp -d)
stage=
cleanup() {
    if mountpoint -q "$root"; then umount "$root"; fi
    rmdir "$root"
    if [[ -n $stage ]]; then
        for f in init bin/busybox bin/read-exact dev/console dev/null root-stream.env; do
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
fs=$(findmnt -n -o FSTYPE /)
if grep -qw ut_stream_root_test=1 /proc/cmdline; then
    [ "$fs" = squashfs ]
    grep -Fxq squashfs=verified,ro /run/ut-stream-root-stage
    findmnt -n -o OPTIONS / | grep -Eq '(^|,)ro(,|$)'
else
    [ "$fs" = ext4 ]
fi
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
printf 'UT-FULL-ROOT-OK pid1=systemd fs=%s dbus=ok journal=ok\n' "$fs"
CHECK
# Prevent unit generator output from adding unrelated hardware services.
for g in system-generators; do
    install -d "$root/etc/systemd/$g"
    for f in "$root/usr/lib/systemd/$g/"*; do
        [[ -e $f ]] && ln -sfnT /dev/null "$root/etc/systemd/$g/${f##*/}"
    done
done
if [[ $mode == stream-squashfs ]]; then
    mksquashfs "$root" "$out/root-test.squashfs" -noappend -one-file-system -comp xz -processors 4 -no-progress > "$out/mksquashfs.log"
    stream_hash=$(sha256sum "$out/root-test.squashfs" | cut -d ' ' -f 1)
    stream_size=$(stat -c %s "$out/root-test.squashfs")
    [[ $stream_size -gt 0 && $stream_size -le $((1024 * 1024 * 1024)) ]]
fi
umount "$root"
if [[ $mode == stream-squashfs ]]; then unlink "$out/root-test.img"; fi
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
    if [[ $mode == stream-squashfs ]]; then
        printf 'root_bytes=%s\nroot_sha256=%s\n' "$stream_size" "$stream_hash" > "$stage/root-stream.env"
        cc -std=c11 -O2 -Wall -Wextra -Werror -static -x c -o "$stage/bin/read-exact" - <<'C'
#include <errno.h>
#include <stdlib.h>
#include <unistd.h>
int main(int argc, char **argv) {
    static unsigned char buf[65536];
    char *end;
    if (argc != 2) return 2;
    errno = 0;
    unsigned long left = strtoul(argv[1], &end, 10);
    if (errno || end == argv[1] || *end || !left || left > 1073741824UL) return 2;
    while (left) {
        ssize_t got = read(STDIN_FILENO, buf, left < sizeof buf ? left : sizeof buf);
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) return 1;
        for (ssize_t pos = 0; pos < got;) {
            ssize_t n = write(STDOUT_FILENO, buf + pos, got - pos);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) return 1;
            pos += n;
        }
        left -= got;
    }
    return 0;
}
C
    fi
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
if [ -f /root-stream.env ]; then
    . /root-stream.env
    n=0
    while [ ! -c /dev/vport0p1 ] && [ "$n" -lt 15 ]; do
        "$B" sleep 1
        n=$((n+1))
    done
    [ -c /dev/vport0p1 ] || fail stream-device
    # Reserve space for the handoff marker and systemd runtime state as well.
    "$B" mount -t tmpfs -o "size=$((root_bytes + 67108864)),mode=0755" tmpfs /run || fail stream-tmpfs
    printf 'UT-ROOT-STREAM-READY\n' >/dev/console
    # The host harness bounds the lifetime of this test-only receiver.
    /bin/read-exact "$root_bytes" </dev/vport0p1 >/run/root.squashfs || fail stream-read
    [ "$("$B" stat -c %s /run/root.squashfs)" = "$root_bytes" ] || fail stream-length
    printf '%s  /run/root.squashfs\n' "$root_sha256" | "$B" sha256sum -c - || fail stream-hash
    "$B" losetup -r /dev/loop0 /run/root.squashfs || fail stream-loop
    "$B" mount -t squashfs -o ro /dev/loop0 /newroot || fail stream-mount
    "$B" rm /run/root.squashfs || fail stream-unlink
    printf 'squashfs=verified,ro\n' >/run/ut-stream-root-stage
else
    n=0
    while [ ! -b /dev/vda ] && [ "$n" -lt 10 ]; do
        "$B" sleep 1
        n=$((n+1))
    done
    [ -b /dev/vda ] || fail device
    "$B" mount -t ext4 -o ro,noload /dev/vda /newroot || fail mount
    printf 'ext4=ro,noload\n' >/run/ut-switch-root-stage
fi
"$B" grep -qx VARIANT_ID=touch /newroot/usr/lib/os-release || fail identity
[ -x /newroot/sbin/init ] || fail init
printf 'UT-SWITCH-ROOT-HANDOFF\n' >/dev/console
for fs in proc sys run dev; do
    "$B" mount -o move "/$fs" "/newroot/$fs" || fail "$fs-move"
done
exec "$B" switch_root /newroot /sbin/init
INIT
    (cd "$stage"; find . -print0 | sort -z | cpio --quiet --null -o -H newc | gzip -n) > "$out/switch-root.cpio.gz"
    initrd=(-initrd "$out/switch-root.cpio.gz")
    bootargs='console=ttyAMA0 rdinit=/init systemd.unit=ut-full-root.target ut_switch_root_test=1 panic=-1'
fi
if [[ $mode == stream-squashfs ]]; then
    # QEMU has no block disk or network. virtserialport models transport only;
    # a real Z20 USB receiver still needs a separate implementation and board test.
    python3 - "$out" <<'PY'
import pathlib, shutil, socket, subprocess, sys, tempfile, time

out = pathlib.Path(sys.argv[1])
ok = b'UT-FULL-ROOT-OK pid1=systemd fs=squashfs dbus=ok journal=ok'

with tempfile.TemporaryDirectory(prefix='ut-stream-') as scratch:
    for case, marker in [('valid', ok), ('corrupt', b'UT-SWITCH-ROOT-FAIL stage=stream-hash')]:
        path = f'{scratch}/{case}.sock'
        log = out / f'qemu-{case}.log'
        with log.open('wb') as output, socket.socket(socket.AF_UNIX) as conn:
            cmd = ['qemu-system-aarch64', '-M', 'virt', '-cpu', 'cortex-a57', '-m', '3072', '-smp', '2',
                   '-nographic', '-nic', 'none', '-no-reboot', '-kernel', str(out / 'qemu-kernel'),
                   '-initrd', str(out / 'switch-root.cpio.gz'), '-device', 'virtio-serial-device',
                   '-chardev', f'socket,id=rootstream,path={path},server=on,wait=off',
                   '-device', 'virtserialport,chardev=rootstream,name=ut.root', '-append',
                   'console=ttyAMA0 rdinit=/init systemd.unit=ut-full-root.target ut_stream_root_test=1 panic=-1']
            proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT)
            try:
                def wait_for(check, seconds):
                    deadline = time.monotonic() + seconds
                    while time.monotonic() < deadline and proc.poll() is None:
                        if check():
                            return
                        time.sleep(0.2)
                    raise RuntimeError(f'{case}: expected checkpoint missing; see {log}')

                wait_for(lambda: pathlib.Path(path).exists(), 10)
                conn.settimeout(90)
                conn.connect(path)
                wait_for(lambda: b'UT-ROOT-STREAM-READY' in log.read_bytes().splitlines(), 35)
                with (out / 'root-test.squashfs').open('rb') as image, conn.makefile('wb') as stream:
                    if case == 'corrupt':
                        stream.write(bytes([image.read(1)[0] ^ 1]))
                    shutil.copyfileobj(image, stream, 1024 * 1024)
                wait_for(lambda: marker in log.read_bytes().splitlines(), 100)
                if case == 'corrupt' and b'UT-SWITCH-ROOT-HANDOFF' in log.read_bytes():
                    raise RuntimeError('Corrupt input unexpectedly reached handoff')
                print(f'{case}: {marker.decode()}')
            finally:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
PY
else
    rc=0
    timeout 35 qemu-system-aarch64 -M virt -cpu cortex-a57 -m 1024 -smp 2 \
        -nographic -nic none -no-reboot -kernel "$out/qemu-kernel" \
        -drive "if=none,id=root,format=raw,snapshot=on,file=$out/root-test.img" \
        -device virtio-blk-device,drive=root \
        "${initrd[@]}" -append "$bootargs" \
        < /dev/null > "$out/qemu.log" 2>&1 || rc=$?
    [[ $rc == 0 || $rc == 124 ]]
    tr -d '\r' < "$out/qemu.log" | grep -Fx 'UT-FULL-ROOT-OK pid1=systemd fs=ext4 dbus=ok journal=ok'
fi
unlink "$out/qemu-kernel"
printf '%s  %s\n' "$expected" "$base" | sha256sum --check --status
TEST
