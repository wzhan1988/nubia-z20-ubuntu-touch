#!/bin/bash
# 在 ut24 内运行：官方内核 + 干净 halium ramdisk 打 boot.img。
set -eu
PORT=/mnt/ut-port
MK=$HOME/utwork/downloads/android_system_tools_mkbootimg/mkbootimg.py
KERNEL=$HOME/utwork/KERNEL_OBJ_OFFICIAL/arch/arm64/boot/Image
RAMDISK="${RAMDISK:-$PORT/build-tools/workdir/downloads/halium-boot-ramdisk.img}"
CMDFILE="${CMDLINE_FILE:-$PORT/firmware/k19-cmdline.txt}"
OUT="${1:-$PORT/firmware/out/boot-official-halium.img}"

case "$RAMDISK" in *nxlog*) echo "!! 拒绝 nxlog ramdisk"; exit 1 ;; esac
[ -f "$KERNEL" ] || { echo "!! 内核不存在，先跑 build-official-halium-kernel.sh"; exit 1; }
[ -f "$MK" ] || { echo "!! mkbootimg 不存在"; exit 1; }

CMD="$(tr -d '\n' < "$CMDFILE")"
echo "kernel: $(stat -c %s "$KERNEL") B  cmdline ${#CMD} 字符"

python3 "$MK" \
  --kernel "$KERNEL" \
  --ramdisk "$RAMDISK" \
  --header_version 2 \
  --dtb "$PORT/firmware/nx627j-dtb-a11.bin" --dtb_offset 0x01f00000 \
  --recovery_dtbo "$PORT/firmware/nx627j-recovery-dtbo-a11.bin" \
  --cmdline "$CMD" \
  --base 0 --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 \
  --second_offset 0x00000000 --tags_offset 0x00000100 --pagesize 4096 \
  --os_version 11.0.0 --os_patch_level 2022-02 \
  -o "$OUT"

python3 - "$OUT" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read(4096)
assert d[:8] == b"ANDROID!"
ks, rs = struct.unpack("<I", d[8:12])[0], struct.unpack("<I", d[16:20])[0]
hv = struct.unpack("<I", d[40:44])[0]
print("OK: kernel=%d ramdisk=%d header_version=%d" % (ks, rs, hv))
PY
echo "产物: $OUT"
