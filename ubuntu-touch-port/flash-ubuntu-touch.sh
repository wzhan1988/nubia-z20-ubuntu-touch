#!/bin/bash
# 刷入 Ubuntu Touch (Halium 11) 到 nubia Z20 / NX627J
#
# 硬性约束：
#   1. 每次刷写前必须执行 fastboot oem nubia_unlock NUBIA_NX627J
#   2. 绝不刷 dtbo（本机 dtbo 分区含板级 overlay，刷错直接无法启动）
#   3. 只动 boot 和 system 两个分区
#
# 回滚：bash restore-stock-boot.sh（boot 用 backup/images/lun4/boot.bin）

set -euo pipefail
cd "$(dirname "$0")"

BOOT_IMG="firmware/out/nx627j-boot-ota.img"
SYSTEM_IMG="firmware/out/nx627j-system-ota.img"
UNLOCK_CODE="NUBIA_NX627J"

for f in "$BOOT_IMG" "$SYSTEM_IMG"; do
    [ -f "$f" ] || { echo "缺少镜像: $f"; exit 1; }
done

echo "=== 1/5 检查设备 ==="
if ! fastboot devices | grep -q fastboot; then
    echo "fastboot 里没有设备。"
    echo "  长按电源 15~20 秒强制关机 → 按住 音量下 + 电源 进入 bootloader"
    exit 1
fi
fastboot devices

echo "=== 2/5 解锁分区写保护 ==="
fastboot oem nubia_unlock "$UNLOCK_CODE"
sleep 1

echo "=== 3/5 刷 boot（$BOOT_IMG）==="
fastboot flash boot "$BOOT_IMG"

echo "=== 4/5 刷 system（$SYSTEM_IMG，3.2 GB 稀疏，约 1~3 分钟）==="
time fastboot flash system "$SYSTEM_IMG"

echo "=== 5/5 重启 ==="
fastboot reboot

echo
echo "已刷完。观察 USB："
echo "  正常启动 → 会出现 RNDIS/ADB 设备，说明 Halium 已起来"
echo "  10~60 秒后出现 05c6:900e → 早期崩溃，需查内核/dtb"
echo "  一直无枚举 → 卡在 init，需 vbmeta --disable-verity 或查 ramdisk"
