#!/bin/bash
# 在 ut24 内运行：用「已含 systempart/datapart 的 cmdline」重打 boot。
# 生成两个候选，一次只改一个变量，避免混淆：
#   A = 原厂内核 + halium ramdisk + 正确 cmdline（隔离自编内核变量）
#   B = 自编内核 + halium ramdisk + 正确 cmdline（标准 Halium，只修 cmdline）
set -e

PORT=/mnt/ut-port
MK=$HOME/utwork/downloads/android_system_tools_mkbootimg/mkbootimg.py
CMD="$(tr -d '\n' < $PORT/firmware/stock-cmdline-halium.txt)"

echo "cmdline 长度: ${#CMD}"
echo "$CMD" | grep -o 'systempart=[^ ]*\|datapart=[^ ]*'

pack() {
  local KERNEL="$1" OUT="$2"
  python3 "$MK" \
    --kernel "$KERNEL" \
    --ramdisk "$PORT/build-tools/workdir/downloads/halium-boot-ramdisk.img" \
    --header_version 2 \
    --dtb "$PORT/firmware/nx627j-dtb-a11.bin" --dtb_offset 0x01f00000 \
    --recovery_dtbo "$PORT/firmware/nx627j-recovery-dtbo-a11.bin" \
    --cmdline "$CMD" \
    --base 0 --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 \
    --second_offset 0x00000000 --tags_offset 0x00000100 --pagesize 4096 \
    --os_version 11.0.0 --os_patch_level 2022-02 \
    -o "$OUT"
  ls -l "$OUT"
}

echo "== 候选 A: 原厂内核 =="
pack "$PORT/firmware/stock-kernel-a11.bin" "$PORT/firmware/out/boot-fixed-stockkernel.img"

echo "== 候选 B: 自编内核 =="
pack "$HOME/utwork/downloads/KERNEL_OBJ/arch/arm64/boot/Image" "$PORT/firmware/out/boot-fixed-ourkernel.img"

echo "== 完成 =="
