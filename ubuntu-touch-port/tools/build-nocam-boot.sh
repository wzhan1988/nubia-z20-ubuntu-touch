#!/bin/bash
# 在 ut24 内运行：把「关掉相机栈（CONFIG_SPECTRA_CAMERA=n）+ 保留 DEVTMPFS=y」的自编内核
# 与 halium UT ramdisk、完整 cmdline、NX627J dtb 打成一个 boot.img。
set -e

PORT=/mnt/ut-port
MK=$HOME/utwork/downloads/android_system_tools_mkbootimg/mkbootimg.py
CMDFILE="${CMDLINE_FILE:-$PORT/firmware/stock-cmdline-halium.txt}"
CMD="$(tr -d '\n' < $CMDFILE)"
KERNEL="$HOME/utwork/downloads/KERNEL_OBJ/arch/arm64/boot/Image"
OUT="${1:-$PORT/firmware/out/boot-nocam.img}"
RAMDISK="${RAMDISK:-$PORT/build-tools/workdir/downloads/halium-boot-ramdisk.img}"

[ -f "$KERNEL" ] || { echo "!! 内核 Image 不存在: $KERNEL"; exit 1; }
[ -f "$MK" ] || { echo "!! mkbootimg 不存在: $MK"; exit 1; }

echo "内核: $(ls -l "$KERNEL" | awk '{print $5}') 字节, $(strings "$KERNEL" | grep -m1 -o '4\.14\.[0-9]*-[^ ]*' || true)"
echo "cmdline 长度: ${#CMD}"
echo "$CMD" | grep -o 'systempart=[^ ]*\|datapart=[^ ]*\|console=tty0'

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

ls -l "$OUT"
echo "== 校验页头 =="
python3 - "$OUT" <<'PY'
import struct,sys
d=open(sys.argv[1],'rb').read(4096)
assert d[:8]==b'ANDROID!', '不是 boot.img'
ks,=struct.unpack('<I',d[8:12]); rs,=struct.unpack('<I',d[16:20]); ps,=struct.unpack('<I',d[36:40])
hv,=struct.unpack('<I',d[40:44])
print(f'kernel={ks} ramdisk={rs} page={ps} header_version={hv} magic=OK')
print('cmdline:', d[64:64+512].split(b'\x00')[0].decode('utf8','replace')[:120],'...')
PY
