#!/bin/sh
# NX627J system-as-root 启动探针（v3）
#
# 已验证事实：
#  - /dev/root = system 分区(4.8G)，即本机确实是 system-as-root，内核执行 system 分区的 /init
#  - /cache = /dev/sda7，容量 256MiB（= 524288 个 512B 扇区）
#  - 内核无 console（CONFIG_VT / GENI 串口均未开），pstore 需 root 读不到
#    → 唯一可靠输出通道：把日志裸写进 cache 块设备
#
# v1/v2 教训：
#  - util-linux mount 依赖 /proc，而 jumpercable 用 /proc/self/exe 判断 first-stage，
#    不能提前挂 /proc → 改用 busybox mount，并且日志完全不经过文件系统
#  - 用 dd/od 解析超级块不可靠（busybox od 参数不兼容）
#    → 改用 /sys/class/block/*/size 与 uevent，只需 cat

PATH=/bin:/usr/bin:/sbin:/usr/sbin
export PATH

BB=""
for _c in /bin/busybox /usr/bin/busybox /sbin/busybox; do
	[ -x "$_c" ] && BB="$_c" && break
done

_mount() {
	if [ -n "$BB" ]; then "$BB" mount "$@"; else mount "$@"; fi
}

# devtmpfs：让 /dev 下出现块设备节点
[ -e /dev/null ] || _mount -t devtmpfs devtmpfs /dev >/dev/null 2>&1

# sysfs：用 /sys/class/block 识别分区（jumpercable 之后会再挂一次，叠加无害）
_mount -t sysfs sysfs /sys >/dev/null 2>&1

# cache 的扇区数（512B 单位）：256MiB = 524288
CACHE_SECTORS=524288

find_cache() {
	# 路 1：PARTNAME=cache
	for _u in /sys/class/block/*/uevent; do
		[ -e "$_u" ] || continue
		case "$(cat "$_u" 2>/dev/null)" in
			*PARTNAME=cache*)
				_dn=$(sed -n 's/^DEVNAME=//p' "$_u" 2>/dev/null | head -1)
				[ -n "$_dn" ] && [ -b "/dev/$_dn" ] && { echo "/dev/$_dn"; return 0; }
				;;
		esac
	done
	# 路 2：按容量精确匹配 256MiB 的分区（须是分区，不是整盘）
	for _p in /sys/class/block/sd* /sys/class/block/mmcblk*; do
		[ -f "$_p/partition" ] || continue          # 只认分区
		[ -f "$_p/size" ] || continue
		[ "$(cat "$_p/size" 2>/dev/null)" = "$CACHE_SECTORS" ] || continue
		_dn=$(basename "$_p")
		[ -b "/dev/$_dn" ] && { echo "/dev/$_dn"; return 0; }
	done
	# 路 3：实测设备名兜底（Android 运行时 /cache = sda7）
	for _d in /dev/sda7 /dev/sdb7 /dev/sdc7; do
		[ -b "$_d" ] || continue
		_dn=$(basename "$_d")
		[ "$(cat "/sys/class/block/$_dn/size" 2>/dev/null)" = "$CACHE_SECTORS" ] || continue
		echo "$_d"; return 0
	done
	return 1
}

LOG_DEV=$(find_cache)

if [ -n "$LOG_DEV" ]; then
	exec > "$LOG_DEV" 2>&1
	echo "###############################################################"
	echo "# NX627J BOOT LOG (wrapper v3 alive)  logdev=$LOG_DEV"
	echo "# uptime=$(cat /proc/uptime 2>/dev/null)"
	echo "###############################################################"
else
	exec > /dev/kmsg 2>&1
	echo "NX627J wrapper v3: cache NOT FOUND"
fi

echo "--- busybox: ${BB:-<none>}"
echo "--- /proc 已挂: $([ -e /proc/self/exe ] && echo YES || echo NO)"
echo "--- 块设备:"
ls /dev/sd* /dev/mmcblk* 2>/dev/null | tr '\n' ' '
echo ""
echo "--- 分区容量表(前 30):"
for _p in /sys/class/block/sd* /sys/class/block/mmcblk*; do
	[ -f "$_p/size" ] || continue
	_dn=$(basename "$_p")
	_sz=$(cat "$_p/size" 2>/dev/null)
	_pn=$(sed -n 's/^PARTNAME=//p' "$_p/uevent" 2>/dev/null | head -1)
	echo "    $_dn  sectors=$_sz  part=$_pn"
done | head -30
echo "--- 关键文件:"
for _f in /sbin/init /lib/systemd/systemd /usr/lib/lxc-android-config/common.sh \
	  /etc/system-image/writable-paths /bin/sh /bin/busybox /bin/dash; do
	[ -e "$_f" ] && echo "    OK   $_f" || echo "    MISS $_f"
done
echo "--- 进入 jumpercable first-stage（sh -x 跟踪，stderr 留在本日志）"

exec /bin/sh -x /init.jumpercable "$@"
