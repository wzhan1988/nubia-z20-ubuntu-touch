#!/bin/bash
# Rebuild the NX627J Ubuntu Touch bring-up boot images from committed inputs.
#
# Everything here was proven on the device on 2026-12-06; the images live only in
# firmware/out (gitignored) because they are build output, so this script is the
# recovery path when /tmp or the output tree is lost.
#
# Inputs (all present in the repo):
#   kernel   firmware/out/mainline-probe/boot-mainF.img  -> kernel 2cd3ffe (Image-acm:
#            has USB_CONFIGFS_ACM *and* NCM; the "proven" 9177549 kernel has no ACM,
#            which makes every serial-channel conclusion a false negative)
#            Override with UT_KERNEL_IMAGE=/path/to/Image to test a rebuilt kernel.
#   dtb      firmware/nx627j-dtb-a11.bin
#   dtbo     firmware/nx627j-recovery-dtbo-a11.bin
#   busybox  extracted from any existing mini/Halium ramdisk (static aarch64)
#
# Outputs in firmware/out/ut-bringup/:
#   boot-ut-nc.img    ut.nocontainer=1  -> STABLE: UT systemd reaches multi-user and
#                     ut-shell gives a root shell on /dev/ttyGS0. Screen stays black
#                     because Mir needs the Android container for EGL.
#   boot-report.img   ut.nomount=1      -> stays in initramfs, prints a 9-round report
#                     (stage marks, mounts, newroot listing, systemd ELF, os-release).
#   boot-ut-keep.img  ut.keepserial=1    -> container enabled, usb-moded masked.
#                     WARNING: container autostart currently blocks multi-user.
set -euo pipefail
PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$PORT/firmware/out/ut-bringup"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/utbringup.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

KSRC="$PORT/firmware/out/mainline-probe/boot-mainF.img"
DTB="$PORT/firmware/nx627j-dtb-a11.bin"
DTBO="$PORT/firmware/nx627j-recovery-dtbo-a11.bin"
BASE="$PORT/firmware/cmdline-mainline-nousb.txt"

for f in "$KSRC" "$DTB" "$DTBO" "$BASE"; do
    [ -s "$f" ] || { echo "缺少输入: $f" >&2; exit 1; }
done
mkdir -p "$OUT"

# Kernel and busybox are both carried inside images the repo already has, so they
# are extracted by structure, never by filename size.
python3 - "$PORT" "$WORK" <<'PY'
import struct, gzip, sys
from pathlib import Path
port, work = Path(sys.argv[1]), Path(sys.argv[2])

def parts(p):
    d = open(p, 'rb'); h = d.read(64)
    ks = struct.unpack_from('<I', h, 8)[0]
    rs = struct.unpack_from('<I', h, 16)[0]
    pg = struct.unpack_from('<I', h, 36)[0]
    d.seek(pg); k = d.read(ks)
    d.seek(pg + ((ks + pg - 1) // pg) * pg); r = d.read(rs)
    return k, r

def cpioget(blob, want):
    raw = gzip.decompress(blob); i = 0
    while i + 110 < len(raw):
        if raw[i:i+6] not in (b'070701', b'070702'):
            break
        fs = int(raw[i+54:i+62], 16); nsz = int(raw[i+94:i+102], 16)
        name = raw[i+110:i+110+nsz-1].decode('utf8', 'replace')
        do = (i + 110 + nsz + 3) & ~3
        if name == want:
            return raw[do:do+fs]
        i = do + fs; i = (i + 3) & ~3
    return None

k, _ = parts(port / 'firmware/out/mainline-probe/boot-mainF.img')
from os import environ
override = environ.get('UT_KERNEL_IMAGE')
if override:
    k = Path(override).read_bytes()
    src = override
else:
    src = 'boot-mainF.img'
(work / 'Image').write_bytes(k)
print(f"kernel {len(k)} bytes from {src}")

_, r = parts(port / 'firmware/out/mainline-probe/boot-mainG-nocontainer.img')
bb = cpioget(r, 'bin/busybox')
if not bb or bb[:4] != b'\x7fELF':
    raise SystemExit('busybox not found or not ELF')
(work / 'busybox').write_bytes(bb)
print(f"busybox {len(bb)} bytes")
PY

EXTRA="$WORK/extra"
mkdir -p "$EXTRA"
cp "$PORT/tools/boot/ut-status" "$PORT/tools/boot/ut-mount-apexes" "$EXTRA/"
cp "$PORT/tools/boot/ut-status.service" "$PORT/tools/boot/ut-shell.service" "$EXTRA/"
chmod 0755 "$EXTRA/ut-status" "$EXTRA/ut-mount-apexes"
# Optional same-tree WiFi module (built by porting qcacld-3.0 into this kernel):
# the init script copies it to /lib/modules/4.14.83-perf/ in the new root.
if [ -n "${UT_WLAN_KO:-}" ] && [ -f "${UT_WLAN_KO}" ]; then
    cp "$UT_WLAN_KO" "$EXTRA/wlan.ko"
    echo "wlan.ko $(stat -c %s "$UT_WLAN_KO") bytes from $UT_WLAN_KO"
fi

python3 "$PORT/tools/build-mini-initramfs.py" \
    "$WORK/busybox" "$PORT/tools/boot/ut-main-init" "$WORK/ramdisk.cpio.gz" "$EXTRA" >/dev/null

base=$(tr -d '\n' < "$BASE")
build() {   # build NAME EXTRA-CMDLINE
    printf '%s %s\n' "$base" "$2" > "$WORK/cmdline.txt"
    python3 "$PORT/tools/build-boot-image.py" "$WORK/Image" "$WORK/ramdisk.cpio.gz" \
        "$DTB" "$DTBO" "$WORK/cmdline.txt" "$OUT/$1" | head -1
}

build boot-ut-nc.img   ut.nocontainer=1
build boot-report.img  ut.nomount=1
build boot-ut-keep.img ut.keepserial=1

echo "== 产物 =="
shasum -a 256 "$OUT"/*.img
