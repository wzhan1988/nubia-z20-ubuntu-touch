#!/bin/bash
# 一键：刷回原厂 system → 等 Android → 进 EDL → 读 cache 里的 NX627J 启动日志
# 前提：手机在 fastboot
set -uo pipefail

PORT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PORT" || exit 1

echo "===== 1. 检查 fastboot"
fastboot devices || { echo "!! 不在 fastboot"; exit 1; }
fastboot devices | grep -q fastboot || { echo "!! 不在 fastboot"; exit 1; }

echo "===== 2. 刷回原厂 system（约 2.5 分钟）"
fastboot oem nubia_unlock NUBIA_NX627J 2>&1 | tail -1
sleep 1
time fastboot flash system backup/images/lun0/system.bin 2>&1 | tail -4

echo "===== 3. 重启并等待 Android"
fastboot reboot 2>&1 | tail -1
ADB_OK=0
for i in $(seq 1 40); do
	sleep 3
	if adb devices | grep -q "device$"; then
		echo "  [$((i*3))s] adb 上线"
		ADB_OK=1
		break
	fi
done
[ "$ADB_OK" = 1 ] || { echo "!! Android 未启动，无法进 EDL"; exit 1; }

echo "===== 4. 进入 EDL"
adb shell reboot edl 2>&1 | head -1
for i in $(seq 1 20); do
	sleep 2
	if python3 -c "
import usb.core,sys
sys.exit(0 if usb.core.find(idVendor=0x05c6,idProduct=0x9008) else 1)
" 2>/dev/null; then
		echo "  [$((i*2))s] 9008 就绪"
		break
	fi
done

echo "===== 5. 读取 cache 日志"
sleep 2
bash tools/read-cache-log.sh 2
