#!/bin/sh
# NX627J initramfs 探针 (R1)
# 放在 boot ramdisk 根目录当 /init，原 /init 改名为 /init.ut。
# 只要内核执行了 ramdisk 的 /init，本脚本第一屏就会落盘到 cache。
# 日志通道：cache (UFS sda7, 256MiB) 偏移 0，裸写，绕过文件系统。

PATH=/bin:/sbin:/usr/bin:/usr/sbin
export PATH

mkdir -p /nd /ns 2>/dev/null
mount -t devtmpfs devtmpfs /nd 2>/dev/null
mount -t sysfs sysfs /ns 2>/dev/null

# 找 cache：先认 sda7，再按 524288 个 512B 扇区(=256MiB)扫
LOG=""
for _d in /nd/sda7 /nd/sdb7 /nd/sdc7; do
	[ -b "$_d" ] || continue
	echo "$_d"
	break
done > /tmp/.cand 2>/dev/null
[ -s /tmp/.cand ] && LOG=$(cat /tmp/.cand)

if [ -z "$LOG" ]; then
	for _p in /ns/class/block/*; do
		[ -f "$_p/partition" ] || continue
		_n=${_p##*/}
		_s=$(cat "$_p/size" 2>/dev/null)
		if [ "$_s" = "524288" ]; then LOG=/nd/$_n; break; fi
	done
fi

if [ -n "$LOG" ] && [ -b "$LOG" ]; then
	exec > "$LOG" 2>&1
else
	exec > /dev/console 2>&1
fi

echo "###############################################################"
echo "# NX627JR1  ramdisk /init EXECUTED   logdev=${LOG:-none}"
echo "###############################################################"
echo "--- cmdline:"
cat /proc/cmdline 2>/dev/null
echo ""
echo "--- /init self: $(ls -l /init 2>/dev/null)"
echo "--- /init.ut:  $(ls -l /init.ut 2>/dev/null)"
echo "--- /dev nodes: $(ls /nd 2>/dev/null | tr '\n' ' ')"
echo "--- 分区表:"
for _p in /ns/class/block/*; do
	[ -f "$_p/partition" ] || continue
	_n=${_p##*/}
	echo "    $_n $(cat "$_p/size" 2>/dev/null)"
done
echo "--- /dev/disk/by-partlabel:"
ls -l /dev/disk/by-partlabel 2>/dev/null | head -20
echo "--- 即将执行原 init: sh -x /init.ut"
echo ""

exec /bin/sh -x /init.ut "$@"
