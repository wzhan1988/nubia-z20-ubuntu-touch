#!/bin/sh
# NX627J 调试钩子（挂到 initramfs 的 /scripts/init-top 里，由 ORDER 调用）
#
# 背景：原厂内核 CONFIG_VT=n、没有串口控制台，内核/initramfs 的任何输出都看不见。
# 办法：把日志实时镜像写入 cache 分区（256MiB，GPT Length 0x10000000），
#      断电不丢，之后用 EDL(Firehose) 读回 cache 即可看到完整启动日志。
#
# cache 原始内容已备份在 backup/images/lun0/cache.bin，可随时恢复。

NX_LOG=/bootlog.txt
: > "$NX_LOG"

# 按扇区数定位 cache：0x10000000 / 512 = 524288
NX_CACHE=""
for b in /sys/class/block/mmcblk0p* /sys/class/block/sd*; do
	[ -f "$b/size" ] || continue
	if [ "$(cat "$b/size" 2>/dev/null)" = "524288" ]; then
		NX_CACHE="/dev/$(basename "$b")"
		break
	fi
done

{
	echo "=== NX627J-HALIUM-DEBUG v1 ==="
	echo "--- cmdline"
	cat /proc/cmdline
	echo "--- block devices: name sectors"
	for b in /sys/class/block/*; do
		n=$(basename "$b")
		case "$n" in
		ram*|loop*|zram*|dm-*|md*) continue ;;
		esac
		echo "$n $(cat "$b/size" 2>/dev/null)"
	done
	echo "--- CACHE=$NX_CACHE"
} >>"$NX_LOG" 2>&1

# 不依赖 udev，按 GPT 长度直接建立 by-partlabel 链接
mkdir -p /dev/disk/by-partlabel
for b in /sys/class/block/sd* /sys/class/block/mmcblk0p*; do
	[ -f "$b/size" ] || continue
	n=$(basename "$b")
	s=$(cat "$b/size" 2>/dev/null)
	case "$s" in
	10485760) ln -sf "/dev/$n" /dev/disk/by-partlabel/system ;;   # 0x140000000 = 5GiB
	524288)   ln -sf "/dev/$n" /dev/disk/by-partlabel/cache ;;     # 0x10000000 = 256MiB
	196608)   ln -sf "/dev/$n" /dev/disk/by-partlabel/boot ;;      # 0x6000000  = 96MiB
	esac
done

# userdata = 最大的 mmcblk0p 分区
_big=""
_bigs=0
for b in /sys/class/block/sd* /sys/class/block/mmcblk0p*; do
	[ -f "$b/size" ] || continue
	s=$(cat "$b/size" 2>/dev/null)
	[ -n "$s" ] || continue
	if [ "$s" -gt "$_bigs" ]; then
		_bigs=$s
		_big=$(basename "$b")
	fi
done
[ -n "$_big" ] && ln -sf "/dev/$_big" /dev/disk/by-partlabel/userdata

{
	echo "--- by-partlabel"
	ls -l /dev/disk/by-partlabel
	echo "--- dev/block head"
	ls /dev | head -40
} >>"$NX_LOG" 2>&1

# 把日志（最多 192KiB）写到 cache 起始处，带 magic 头
_nx_mirror() {
	[ -n "$NX_CACHE" ] || return 0
	{
		printf 'NX627JLOG1\n'
		dd if="$NX_LOG" bs=4096 count=48 2>/dev/null
	} | dd of="$NX_CACHE" bs=4096 conv=notrunc 2>/dev/null
	sync
}

_nx_mirror

# 后台持续镜像，保证 panic 前的内容已落地
if [ -n "$NX_CACHE" ]; then
	(
		while :; do
			sleep 2
			_nx_mirror
		done
	) &
	echo "--- mirror pid $!" >>"$NX_LOG" 2>&1
fi
