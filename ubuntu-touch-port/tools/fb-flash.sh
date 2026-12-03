#!/bin/bash
# 带校验的刷写脚本：每一步都检查 fastboot 的真实返回，不再静默失败。
# 用法: bash tools/fb-flash.sh <boot镜像路径>
set -uo pipefail

IMG="${1:-}"
if [ -z "$IMG" ] || [ ! -f "$IMG" ]; then
	echo "用法: $0 <boot.img>"
	exit 1
fi

echo "== 等待 fastboot 设备（最多 90s）"
ok=0
for i in $(seq 1 30); do
	if fastboot devices 2>/dev/null | grep -q fastboot; then
		ok=1
		break
	fi
	sleep 3
done
if [ "$ok" != "1" ]; then
	echo "!! 没有 fastboot 设备"
	fastboot devices 2>&1
	exit 1
fi
fastboot devices

echo "== 解锁分区写保护 (nubia_unlock)"
OUT=$(fastboot oem nubia_unlock NUBIA_NX627J 2>&1)
echo "$OUT"
if ! echo "$OUT" | grep -q "OKAY"; then
	echo "!! 解锁未返回 OKAY，中止"
	exit 1
fi

echo "== 刷写 boot: $IMG ($(stat -f%z "$IMG" 2>/dev/null || stat -c%s "$IMG") 字节)"
OUT=$(fastboot flash boot "$IMG" 2>&1)
echo "$OUT"
if ! echo "$OUT" | grep -q "OKAY"; then
	echo "!! flash 未返回 OKAY，中止"
	exit 1
fi
if echo "$OUT" | grep -qi "FAILED"; then
	echo "!! flash 报错"
	exit 1
fi
echo "== 刷写确认成功"
echo "$OUT" | grep -iE "Finished|seconds" || true

echo "== 重启"
fastboot reboot 2>&1 | tail -2
