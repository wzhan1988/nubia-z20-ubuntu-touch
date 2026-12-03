#!/bin/bash
# v4 探针刷写：清零 misc BCB → 刷 v4 boot → reboot
# 判据（§0.6）：设备主动进 fastboot = 探针 /init 已执行
# 回滚依据：backup/images/lun4/boot.bin（原厂 boot）、backup/images/lun0/misc.bin（原厂 misc）
set -uo pipefail
cd "$(dirname "$0")/.."
PORT=$PWD

MISC=$PORT/firmware/out/misc-clean.bin
BOOT=$PORT/firmware/out/nx627j-rdprobe4.img
STOCK_BOOT=$PORT/backup/images/lun4/boot.bin
STOCK_MISC=$PORT/backup/images/lun0/misc.bin

for f in "$MISC" "$BOOT" "$STOCK_BOOT" "$STOCK_MISC"; do
  [ -f "$f" ] || { echo "缺少 $f"; exit 1; }
done
echo "回滚依据确认: $(du -h "$STOCK_BOOT" | cut -f1) boot + $(du -h "$STOCK_MISC" | cut -f1) misc"

echo "=== [0] 设备当前 adb 状态 ==="
adb devices
if ! adb devices | grep -q 'ABCDEF01.*device'; then
  echo "!! 设备不在 adb 状态，请先恢复原厂 Android"; exit 1
fi

echo "=== [1] 从 Android 进 bootloader ==="
adb reboot bootloader
ok=0
for i in $(seq 1 40); do
  fastboot devices 2>/dev/null | grep -q fastboot && { ok=1; break; }
  sleep 2
done
[ "$ok" = 1 ] || { echo "!! 未进 fastboot"; exit 1; }
fastboot devices

echo "=== [2] 解锁分区写保护（硬性约束 §0.1，每次刷写必做）==="
OUT=$(fastboot oem nubia_unlock NUBIA_NX627J 2>&1); echo "$OUT"
echo "$OUT" | grep -q OKAY || { echo "!! 解锁失败"; exit 1; }

echo "=== [3] 刷 clean misc（清零 BCB，建立干净基线）==="
OUT=$(fastboot flash misc "$MISC" 2>&1); echo "$OUT"
echo "$OUT" | grep -q OKAY || { echo "!! misc 刷写失败"; exit 1; }

echo "=== [4] 刷 v4 boot（含 NX627JB4 静态探针）==="
OUT=$(fastboot flash boot "$BOOT" 2>&1); echo "$OUT"
echo "$OUT" | grep -q OKAY || { echo "!! boot 刷写失败"; exit 1; }

echo "=== [5] 重启，接下来由 watch-v4.py 观察判据 ==="
fastboot reboot 2>&1 | tail -2
echo "== 刷写阶段完成"
