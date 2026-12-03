#!/bin/bash
# 把编译出的内核镜像与原厂 SoC dtb 表拼接，复刻原厂 boot.img 的内核 blob 布局。
#
# 依据（解析自原厂 NX627J Android 9 boot.img）：
#   kernel_size = 40993773
#   前 37179424 字节 = 未压缩 Image
#   后  3814349 字节 = SoC 级 dtb 表（8 个 sm8150/sa8155 变体 + 1 个 173B 结尾项）
#   header: dtb_size = 0, recovery_dtbo_size = 0  ← dtb 不是独立段
#
# 用法: ./make-Image-dtb.sh <KERNEL_OBJ> <dtbtable.bin>
set -e

KOBJ="$1"
DTBTAB="$2"
BOOTDIR="$KOBJ/arch/arm64/boot"

if [ ! -f "$DTBTAB" ]; then
    echo "dtb 表不存在: $DTBTAB" >&2
    exit 1
fi

if [ -f "$BOOTDIR/Image.gz" ]; then
    # 原厂用未压缩 Image；若只有 Image.gz，先解压以保持一致
    gunzip -c "$BOOTDIR/Image.gz" > "$BOOTDIR/Image"
fi

if [ ! -f "$BOOTDIR/Image" ]; then
    echo "找不到内核 Image" >&2
    exit 1
fi

cat "$BOOTDIR/Image" "$DTBTAB" > "$BOOTDIR/Image.gz-dtb"

echo "生成 $BOOTDIR/Image.gz-dtb"
ls -l "$BOOTDIR/Image" "$DTBTAB" "$BOOTDIR/Image.gz-dtb"
