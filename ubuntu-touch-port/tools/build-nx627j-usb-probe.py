#!/usr/bin/env python3
"""Build a storage-independent diagnostic initramfs from the cached static BusyBox."""
import gzip
from pathlib import Path
import stat
import struct
import sys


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


if __name__ == '__main__':
    source, target = map(Path, sys.argv[1:])
    with target.open('xb') as output:
        output.write(build(busybox_from(gzip.decompress(source.read_bytes()))))
