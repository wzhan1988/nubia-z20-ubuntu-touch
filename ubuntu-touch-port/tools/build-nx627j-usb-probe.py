#!/usr/bin/env python3
"""Build a storage-independent diagnostic initramfs from the cached static BusyBox."""
import argparse
import gzip
import hashlib
from pathlib import Path
import stat
import struct
import sys
import uuid


def busybox_from(archive):
    links = {}
    key = None
    i = 0
    while archive[i:i + 6] in (b'070701', b'070702'):
        header = archive[i:i + 110]
        fields = [int(header[j:j + 8], 16) for j in range(6, 110, 8)]
        size, namesize = fields[6], fields[11]
        name = archive[i + 110:i + 109 + namesize].removeprefix(b'./')
        start = (i + 110 + namesize + 3) & ~3
        identity = (fields[0], fields[7], fields[8])
        if name == b'bin/busybox':
            key = identity
        if size and stat.S_ISREG(fields[1]):
            links[identity] = archive[start:start + size]
        i = (start + size + 3) & ~3
    elf = links.get(key, b'')
    if elf[:6] != b'\x7fELF\x02\x01' or struct.unpack_from('<H', elf, 18)[0] != 183:
        raise SystemExit('BusyBox is not an ARM64 ELF')
    phoff = struct.unpack_from('<Q', elf, 32)[0]
    entsize, count = struct.unpack_from('<HH', elf, 54)
    if any(struct.unpack_from('<I', elf, phoff + n * entsize)[0] == 3 for n in range(count)):
        raise SystemExit('BusyBox requires an ELF interpreter')
    return elf


INIT = b'''#!/bin/busybox sh
B=/bin/busybox
setup() {
    $B mount -t proc proc /proc || return 1
    $B mount -t sysfs sysfs /sys || return 1
    $B mount -t configfs configfs /sys/kernel/config || return 1
    g=/sys/kernel/config/usb_gadget/nx627j_initramfs
    $B mkdir "$g" && cd "$g" || return 1
    $B printf 0x0525 > idVendor && $B printf 0xa4a2 > idProduct || return 1
    $B mkdir -p strings/0x409 configs/c.1/strings/0x409 functions/rndis.usb0 || return 1
    $B printf NX627J-INITRAMFS-ONLY > strings/0x409/product || return 1
    $B printf NX627J-INITRAMFS-ONLY > strings/0x409/serialnumber || return 1
    $B printf INITRAMFS > configs/c.1/strings/0x409/configuration || return 1
    $B ln -s functions/rndis.usb0 configs/c.1/ || return 1
    for u in /sys/class/udc/*; do
        if [ -e "$u" ] && $B printf "%s" "${u##*/}" > UDC; then return 0; fi
    done
    return 1
}
setup
$B sleep 35
$B reboot -f
while :; do $B sleep 60; done
'''


def build(elf):
    archive = bytearray()

    def add(ino, name, mode, contents=b''):
        name = name.encode() + b'\0'
        fields = (ino, mode, 0, 0, 1, 0, len(contents), 0, 0, 0, 0, len(name), 0)
        archive.extend(b'070701' + ''.join(f'{v:08x}' for v in fields).encode() + name)
        archive.extend(b'\0' * (-len(archive) % 4))
        archive.extend(contents)
        archive.extend(b'\0' * (-len(archive) % 4))

    for i, name in enumerate(('bin', 'proc', 'sys', 'dev'), 1):
        add(i, name, stat.S_IFDIR | 0o755)
    add(5, 'bin/busybox', stat.S_IFREG | 0o755, elf)
    add(6, 'init', stat.S_IFREG | 0o755, INIT)
    add(7, 'TRAILER!!!', 0)
    return gzip.compress(archive, mtime=0)


HALIUM_SHA256 = 'da1073d025e3ffca88b70463841509260e364771ce0733ed76a0b6eaf7eedc8e'


def halium_checkpoint(compressed, *, after_udev=False, otg_uuid=None):
    if hashlib.sha256(compressed).hexdigest() != HALIUM_SHA256:
        raise SystemExit('Unaudited Halium archive: review the init prefix before updating the hash')
    archive = gzip.decompress(compressed)
    i = 0
    while archive[i:i + 6] == b'070701':
        head = archive[i:i + 110]
        size, namesize = (int(head[p:p + 8], 16) for p in (54, 94))
        name = archive[i + 110:i + 109 + namesize]
        start = (i + 110 + namesize + 3) & ~3
        end = (start + size + 3) & ~3
        if name == b'init':
            original = archive[start:start + size]
            boundary = (b'\nmaybe_break modules\n' if after_udev else b'\nmaybe_break top\n')
            if original.count(boundary) != 1:
                raise SystemExit('Cannot locate requested Halium checkpoint')
            prefix = original.split(boundary, 1)[0]
            # Halium has already mounted proc/sysfs. Neither variant reaches root mounting.
            setup = INIT.split(b'\n', 1)[1].split(b'\nsetup\n', 1)[0]
            setup = b'\n'.join(line for line in setup.splitlines()
                               if b'mount -t proc ' not in line and b'mount -t sysfs ' not in line)
            label = b'NX627J-HALIUM-UDEV' if after_udev else b'NX627J-HALIUM-PRETOP'
            setup = setup.replace(b'NX627J-INITRAMFS-ONLY', label)
            checks = b'''
if [ "$BOOT" = halium ] && [ -d /sys/class/udc ] &&
   [ -r /proc/cmdline ] && [ -d /run/initramfs ]; then
    setup
fi
while :; do /bin/busybox sleep 60; done
'''
            if after_udev:
                # Bind before init-top so a stalled hook does not erase all evidence.
                hook = b'\nrun_scripts /scripts/init-top\n'
                if prefix.count(hook) != 1:
                    raise SystemExit('Cannot locate audited init-top invocation')
                prefix = prefix.replace(hook, b'\n')
                checks = b'''
report_stage() (
    cd /sys/kernel/config/usb_gadget/nx627j_initramfs || exit 1
    read -r controller < UDC
    [ -n "$controller" ] || exit 1
    printf '\\n' > UDC || exit 1
    printf '%s' "$1" > strings/0x409/product || exit 1
    printf '%s' "$1" > strings/0x409/serialnumber || exit 1
    printf '%s' "$controller" > UDC
)
if [ "$BOOT" = halium ] && [ -r /proc/cmdline ] && [ -d /run/initramfs ]; then
    setup
    run_scripts /scripts/init-top
    report_stage NX627J-UDEV-TOPRETURN
    if [ ! -S /run/udev/control ]; then
        report_stage NX627J-UDEV-NO-SOCKET
    elif ! udevadm settle --timeout=10; then
        report_stage NX627J-UDEV-SETTLE-FAIL
    else
        has_partition() { [ -L "$1" ] && [ -b "$1" ]; }
        if ! has_partition /dev/disk/by-partlabel/system; then
            report_stage NX627J-UDEV-NO-SYSTEM
        elif ! has_partition /dev/disk/by-partlabel/userdata; then
            report_stage NX627J-UDEV-NO-USERDATA
        else
            report_stage NX627J-HALIUM-UDEV
        fi
    fi
fi
while :; do /bin/busybox sleep 60; done
'''
                setup = setup.replace(label, b'NX627J-UDEV-BEFORE-TOP')
            if otg_uuid is not None:
                # USB host and gadget cannot share the same port. Advertise readiness,
                # release the gadget for the storage test, then report the result.
                setup = setup.replace(b'NX627J-UDEV-BEFORE-TOP', b'NX627J-OTG-@RESULT@')
                checks = br'''
check_systemd() {
    # The audited BusyBox 1.22.1 needs -t; a bare 10 is treated as the command.
    if LC_ALL=C "$B" timeout -t 10 -s KILL "$B" chroot "$1" /lib/systemd/systemd --version > /run/otg-version 2>&1; then
        if "$B" grep -q '^systemd [0-9]' /run/otg-version; then
            echo SYSTEMD-VERSION
            return
        fi
        status=SYSTEMD-BAD-OUTPUT
    else
        rc=$?
        # 137 is SIGKILL (including the timeout), not proof of a timeout.
        status=SYSTEMD-RC$rc
    fi
    # Keep the USB string under 126 characters; hex preserves exact bytes.
    suffix=$("$B" head -c 40 /run/otg-version | "$B" od -An -v -tx1 | "$B" tr -cd '0123456789abcdef')
    echo "$status${suffix:+-$suffix}"
}
check_external_root() (
    B=/bin/busybox
    n=0
    dev=
    while [ "$n" -lt 90 ]; do
        for entry in /sys/class/block/*; do
            path=$($B readlink -f "$entry") || continue
            case "$path" in */usb[0-9]*/*) ;; *) continue ;; esac
            candidate=/dev/${entry##*/}
            [ -b "$candidate" ] || continue
            [ "$(/sbin/blkid -p -s UUID -o value "$candidate")" = @UUID@ ] || continue
            [ "$(/sbin/blkid -p -s TYPE -o value "$candidate")" = ext4 ] || continue
            dev=$candidate
            break 2
        done
        n=$((n + 1))
        $B sleep 1
    done
    [ -n "$dev" ] || exit 2
    $B mkdir -p /run/otg-root || exit 3
    $B mount -t ext4 -o ro,noload,nodev,nosuid "$dev" /run/otg-root || exit 3
    result=$(check_systemd /run/otg-root)
    $B umount /run/otg-root || exit 5
    echo "$result"
)
# A failed bind can leave partial gadget state. Discard only our own config.
clear_probe() (
    cd /sys/kernel/config/usb_gadget/nx627j_initramfs || exit 0
    printf '\\n' > UDC 2>/dev/null
    /bin/busybox rm -f configs/c.1/rndis.usb0
    /bin/busybox rmdir configs/c.1/strings/0x409 configs/c.1 functions/rndis.usb0 strings/0x409
    cd .. || exit 1
    /bin/busybox rmdir nx627j_initramfs
)
result=READY
setup || :
/bin/busybox sleep 20
clear_probe
# Keep output off the result channel; the cached init-top may log to stdout.
run_scripts /scripts/init-top
result=$(check_external_root)
case $? in
    0) ;; 2) result=NO-ROOT ;; 3) result=MOUNT-FAIL ;; 5) result=UNMOUNT-FAIL ;;
    *) result=PROBE-FAIL ;;
esac
until setup; do clear_probe; /bin/busybox sleep 2; done
while :; do /bin/busybox sleep 60; done
'''.replace(b'@UUID@', otg_uuid.encode('ascii'))
                setup = setup.replace(b'@RESULT@', b'${result}')
                setup = setup.replace(b'$B mount -t configfs configfs /sys/kernel/config || return 1',
                                      b'[ -d /sys/kernel/config/usb_gadget ] || $B mount -t configfs configfs /sys/kernel/config || return 1')
            data = prefix + b'\n' + setup + b'\n' + checks
            head = head[:54] + f'{len(data):08x}'.encode() + head[62:]
            return gzip.compress(archive[:i] + head + archive[i + 110:start]
                                 + data + b'\0' * (-len(data) % 4) + archive[end:], mtime=0)
        i = end
    raise SystemExit('No regular /init entry in audited archive')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    stage = parser.add_mutually_exclusive_group()
    stage.add_argument('--halium-pretop', action='store_true', help='stop the audited Halium init before init-top')
    stage.add_argument('--halium-udev', action='store_true', help='stop after init-top, before loading modules or mounting root')
    stage.add_argument('--otg-root-uuid', type=uuid.UUID, help='probe a specific USB ext4 root and execute systemd --version')
    parser.add_argument('source', type=Path)
    parser.add_argument('target', type=Path)
    args = parser.parse_args()
    compressed = args.source.read_bytes()
    root_uuid = str(args.otg_root_uuid) if args.otg_root_uuid else None
    image = (halium_checkpoint(compressed, after_udev=args.halium_udev or root_uuid is not None,
                               otg_uuid=root_uuid)
             if args.halium_pretop or args.halium_udev or root_uuid is not None
             else build(busybox_from(gzip.decompress(compressed))))
    with args.target.open('xb') as output:
        output.write(image)
