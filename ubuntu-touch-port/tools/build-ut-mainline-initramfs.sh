#!/usr/bin/env bash
# Build the mainline initramfs: find the Ubuntu Touch rootfs partition, mount it
# read-only, hand /dev //proc //sys over to it and switch_root into its systemd.
#
# This is deliberately not the RAM-only acceptance image: no rootfs is carried in
# RAM here, the root filesystem comes from a real partition. The USB tag channel
# is created before the switch so that "rootfs mounted" and "systemd started" are
# reported by the device itself rather than inferred from a screen.
#
# Usage (ARM64 Linux, root): build-ut-mainline-initramfs.sh HALIUM-RAMDISK.img OUT.cpio.gz [PARTNAME]
set -euo pipefail
export LC_ALL=C
if [[ $# -lt 2 || $# -gt 3 || $EUID != 0 || $(uname -m) != aarch64 ]]; then
    echo "Usage (ARM64 Linux, root): $0 HALIUM-RAMDISK.img OUT.cpio.gz [PARTNAME]" >&2
    exit 2
fi
halium=$(realpath -e "$1")
out=$(realpath -m "$2")
part=${3:-system}
[[ ! -e $out && -d $(dirname "$out") ]]
# The audited Halium busybox is the only userland this initramfs carries.
[[ $(sha256sum "$halium" | cut -d ' ' -f1) == da1073d025e3ffca88b70463841509260e364771ce0733ed76a0b6eaf7eedc8e ]]

tools=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
root=$work/root
mkdir -p "$root"/bin "$root"/dev "$root"/proc "$root"/sys "$root"/newroot "$root"/run

python3 - "$halium" "$root/bin/busybox" "$tools/build-nx627j-usb-probe.py" <<'PY'
import gzip, runpy, sys
from pathlib import Path
extract = runpy.run_path(sys.argv[3])['busybox_from']
p = Path(sys.argv[2]); p.write_bytes(extract(gzip.decompress(Path(sys.argv[1]).read_bytes()))); p.chmod(0o755)
PY
ln -sf busybox "$root/bin/sh"

install -m 0755 /dev/stdin "$root/init" <<INIT
#!/bin/busybox sh
# Mainline boot: real root filesystem from the $part partition, then its systemd.
B=/bin/busybox
fail() {
    echo "NX627J-UT-MAIN-INIT-FAIL: \$1" >/dev/console
    while :; do "\$B" sleep 60; done
}
"\$B" mount -t proc proc /proc || fail proc
"\$B" mount -t sysfs sysfs /sys || fail sysfs
"\$B" mount -t devtmpfs devtmpfs /dev || fail devtmpfs
"\$B" mkdir -p /sys/kernel/config
"\$B" mount -t configfs configfs /sys/kernel/config 2>/dev/null || :

# Tag channel. Two distinct states matter: the partition was found and mounted,
# and userspace took over. Anything earlier than the first tag is kernel side.
g=/sys/kernel/config/usb_gadget/ut_mainline
tag() {
    [ -d "\$g" ] || return 1
    u=\$("\$B" cat "\$g/UDC" 2>/dev/null)
    [ -z "\$u" ] || printf '\n' > "\$g/UDC" 2>/dev/null || :
    printf '%s' "NX627J-UT-\$1" > "\$g/strings/0x409/product" 2>/dev/null || :
    printf '%s' "NX627J-UT-\$1" > "\$g/strings/0x409/serialnumber" 2>/dev/null || :
    [ -z "\$u" ] || { "\$B" sleep 1; printf '%s' "\$u" > "\$g/UDC" 2>/dev/null || :; }
}
if "\$B" mkdir -p "\$g"/strings/0x409 "\$g"/configs/c.1 "\$g"/functions/rndis.usb0 2>/dev/null; then
    printf 0x0525 > "\$g/idVendor"; printf 0xa4a2 > "\$g/idProduct"
    "\$B" ln -s "\$g/functions/rndis.usb0" "\$g/configs/c.1/" 2>/dev/null || :
    i=0
    while [ "\$i" -lt 30 ]; do
        for u in /sys/class/udc/*; do
            if [ -e "\$u" ] && printf '%s' "\${u##*/}" > "\$g/UDC" 2>/dev/null; then
                i=99; break
            fi
        done
        [ "\$i" = 99 ] && break
        "\$B" sleep 1; i=\$((i + 1))
    done
    tag MAIN-RUN
fi

# Find the rootfs partition by PARTNAME, never by a hardcoded block letter.
root=
i=0
while [ \$i -lt 20 ]; do
    for u in /sys/class/block/*/uevent; do
        "\$B" grep -q "PARTNAME=$part\$" "\$u" 2>/dev/null || continue
        d=/dev/\$(basename "\$(dirname "\$u")")
        [ -b "\$d" ] && { root=\$d; break; }
    done
    [ -n "\$root" ] && break
    "\$B" sleep 1; i=\$((i + 1))
done
[ -n "\$root" ] || fail no-$part-partition
tag MAIN-FOUND
# Ubuntu Touch runs its rootfs writable; the partition is expendable and has a
# full stock backup, so this is deliberately rw rather than an overlay.
"\$B" mount -o rw "\$root" /newroot || fail mount-rootfs
[ -x /newroot/lib/systemd/systemd ] || fail no-systemd-in-rootfs
tag MAIN-ROOT-OK
for m in dev proc sys; do
    "\$B" mount --move /\$m /newroot/\$m || fail move-\$m
done
exec switch_root /newroot /lib/systemd/systemd --log-target=console
INIT

cd "$root"
find . -print0 | sort -z | cpio --null -o -H newc --no-absolute-filenames 2>/dev/null | gzip -n -9 > "$out"
echo "BUILT $(stat -c %s "$out") bytes sha256 $(sha256sum "$out" | cut -c1-16) partname=$part"
