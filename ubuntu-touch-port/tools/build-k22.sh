#!/bin/bash
# 在 ut24 虚拟机内运行：编 K22（K21 + panic 逼出 900e）。
# 用法: bash /mnt/ut-port/tools/build-k22.sh
#
# K21 = K19 的配置（apparmor/显示控制台族全关，SPECTRA/STMVL53L1=n，PANIC_TIMEOUT=-1）
#     + K19 的 skip_initramfs 旁路（保留，走 ramdisk 路径）
#     + 本轮的 printk 转折点标记 + 12 秒工作队列/阻塞任务栈转储
#     − 完全不含任何写块设备的代码（K18/K19 的 nxk_dump 已回滚，写盘本身可疑）
set -eu
export PATH=$HOME/utwork/downloads/linux-arm64/clang-r383902/bin:/usr/local/bin:$PATH
export CLANG_TRIPLE=aarch64-linux-gnu-
K=$HOME/utwork/downloads/kernel-nx627j
O=$HOME/utwork/downloads/KERNEL_OBJ

cd "$K"
python3 /mnt/ut-port/tools/patch-kernel-k21.py "$K" panic

cp "$HOME/utwork/config.k19" "$O/.config"
MAKE="make O=$O ARCH=arm64 CROSS_COMPILE=aarch64-linux-android- CC=clang LD=ld.lld CLANG_TRIPLE=aarch64-linux-gnu-"
$MAKE olddefconfig 2>&1 | tail -2

echo "--- 关键配置核对"
grep -E "^CONFIG_(PANIC_TIMEOUT|SECURITY_APPARMOR|FRAMEBUFFER_CONSOLE|SPECTRA_CAMERA|INPUT_STMVL53L1|DEVTMPFS|BLK_DEV_INITRD|RD_GZIP)=" "$O/.config" || true

$MAKE -j$(nproc) Image > "$HOME/utwork/k22-build.log" 2>&1 || {
    echo "BUILD FAILED"; tail -40 "$HOME/utwork/k22-build.log"; exit 1; }

IMG=$O/arch/arm64/boot/Image
echo "BUILD_OK $(stat -c %s "$IMG") bytes  sha256 $(sha256sum "$IMG" | cut -c1-16)"
strings "$IMG" | grep -c "NXK " || true
cp "$O/.config" "$HOME/utwork/config.k22"
