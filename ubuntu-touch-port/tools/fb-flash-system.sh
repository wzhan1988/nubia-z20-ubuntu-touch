#!/bin/bash
# 带严格校验的 system 分区刷写脚本（boot 不动）。
# 用法: bash tools/fb-flash-system.sh <system.img> [--no-reboot]
set -uo pipefail

IMG="${1:-}"
REBOOT="${2:-}"
if [ -z "$IMG" ] || [ ! -f "$IMG" ]; then
	echo "用法: $0 <system.img> [--no-reboot]"
	exit 1
fi

echo "== 前置检查 1/4: fastboot 在线 =="
DEV=$(fastboot devices 2>/dev/null | awk '$2=="fastboot"{print $1}')
if [ -z "$DEV" ]; then
	echo "!! 没有 fastboot 设备"
	fastboot devices 2>&1
	exit 1
fi
echo "设备 serial=$DEV"
if [ "$DEV" != "ABCDEF01" ]; then
	echo "!! serial 不是 ABCDEF01，中止"
	exit 1
fi

echo "== 前置检查 2/4: 镜像可读 =="
SZ=$(stat -f%z "$IMG")
echo "镜像 $IMG = $SZ 字节"
if [ "$SZ" -lt 100000000 ]; then
	echo "!! 镜像太小，中止"
	exit 1
fi

echo "== 前置检查 3/4: 回滚依据 =="
for f in backup/images/lun0/system.bin; do
	if [ -f "$f" ]; then
		echo "回滚: $f ($(stat -f%z "$f") 字节) OK"
	else
		echo "!! 缺回滚镜像 $f，中止"
		exit 1
	fi
done

echo "== 前置检查 4/4: 解锁分区写保护 =="
OUT=$(fastboot oem nubia_unlock NUBIA_NX627J 2>&1)
echo "$OUT"
if ! echo "$OUT" | grep -qiE 'OKAY|already.*unlocked'; then
	echo "!! 解锁未返回 OKAY/already unlocked，中止"
	exit 1
fi

echo "== 刷写 system: $(basename "$IMG") =="
OUT=$(fastboot flash system "$IMG" 2>&1)
echo "$OUT"
if ! echo "$OUT" | grep -q "OKAY"; then
	echo "!! flash 未返回 OKAY，中止"
	exit 1
fi
if echo "$OUT" | grep -qi "FAILED"; then
	echo "!! flash 报错，中止"
	exit 1
fi
echo "== 刷写确认成功 =="
echo "$OUT" | grep -iE "Finished|seconds|Sending" || true

if [ "$REBOOT" != "--no-reboot" ]; then
	echo "== 重启 =="
	fastboot reboot 2>&1 | tail -2
fi
