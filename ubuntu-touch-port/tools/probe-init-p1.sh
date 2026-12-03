#!/bin/busybox sh
# NX627J 最小 system-as-root 探针 P1
# 目的：只回答一个问题 —— 内核会不会执行 system 分区根目录的 /init。
# 判据（双重，互不依赖）：
#   1) 行为：本进程永不退出 → 手机不再反复重启
#   2) 数据：日志裸写进 vm-system(128MiB, 262144 扇区) / cache(256MiB, 524288 扇区)
#
# 说明：不挂 /proc 之前不能依赖任何 util-linux；全部用 busybox applet。

BB=/bin/busybox

$BB mount -t devtmpfs dev /dev 2>/dev/null
$BB mount -t sysfs sys /sys 2>/dev/null
$BB mount -t proc proc /proc 2>/dev/null

LOG=""
for _u in /sys/class/block/*; do
	[ -f "$_u/partition" ] || continue
	_n=$($BB basename "$_u")
	_s=$($BB cat "$_u/size" 2>/dev/null)
	if [ "$_s" = "262144" ]; then
		LOG=/dev/$_n            # vm-system 128 MiB —— Android 从不挂载，最安全
	fi
	case "$_s" in
	524288) [ -z "$LOG" ] && LOG=/dev/$_n ;;   # cache 256 MiB，兜底
	esac
done

if [ -n "$LOG" ]; then
	exec > "$LOG" 2>&1
else
	exec > /dev/kmsg 2>&1
fi

echo "=================================================="
echo "NX627JP1  INIT RAN  (system-as-root works)"
echo "logdev=${LOG:-<none>}"
echo "=================================================="
echo "--- /init size: $($BB wc -c < /init 2>/dev/null)"
echo "--- uptime: $($BB cat /proc/uptime 2>/dev/null)"
echo "--- 块设备:"
$BB ls /dev/sd* /dev/mmcblk* 2>/dev/null | $BB tr '\n' ' '
echo ""
echo "--- 分区容量:"
for _u in /sys/class/block/*; do
	[ -f "$_u/partition" ] || continue
	_n=$($BB basename "$_u")
	_s=$($BB cat "$_u/size" 2>/dev/null)
	echo "    $_n sectors=$_s"
done

echo "--- 心跳（每 2 秒一次，共 60 次；用于证明本进程存活）"
_i=0
while [ $_i -lt 60 ]; do
	_i=$((_i+1))
	echo "hb=$_i uptime=$($BB cat /proc/uptime 2>/dev/null)"
	$BB sleep 2
done

echo "--- 心跳完成 120s，仍存活。永久挂住。"
exec $BB sleep 999999
