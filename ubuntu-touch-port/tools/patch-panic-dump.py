#!/usr/bin/env python3
"""在 halium ramdisk 的 scripts/functions 里，给 panic() 加入「写入 cache 分区」的现场转储。"""
import sys

path = sys.argv[1]
s = open(path).read()

DUMP_FN = '''
# --- 移植调试：把 panic 原因与现场写入 cache 分区（256MiB），供主机侧 EDL 读取 ---
_panic_dump() {
	_cache_dev=""
	for _b in /sys/class/block/sd* /sys/class/block/mmcblk*p*; do
		[ -e "$_b" ] || continue
		[ "$(cat $_b/size 2>/dev/null)" = "524288" ] || continue
		_cache_dev="/dev/$(basename $_b)"
		break
	done
	[ -z "$_cache_dev" ] && return 0
	{
		echo "PANIC_REASON_BEGIN"
		echo "$1"
		echo "PANIC_REASON_END"
		echo "--- cmdline:"
		cat /proc/cmdline
		echo "--- block devices:"
		ls /dev/block 2>/dev/null
		echo "--- udc:"
		ls /sys/class/udc 2>/dev/null
		echo "--- mounts:"
		cat /proc/mounts 2>/dev/null
		echo "--- kernel tail:"
		dmesg 2>/dev/null | tail -40
	} > /tmp/panicdump 2>&1
	dd if=/tmp/panicdump of="$_cache_dev" bs=4096 seek=256 conv=notrunc 2>/dev/null
}

'''

anchor = "panic()\n{\n\tlocal console rest\n"
assert anchor in s, "panic() 未找到"
s = s.replace(anchor, DUMP_FN + anchor, 1)

old = '\techo "$@"\n\t# Disallow console access\n'
new = '\techo "$@"\n\t_panic_dump "$@"\n\t# Disallow console access\n'
assert old in s, "echo 锚点未找到"
s = s.replace(old, new, 1)

open(path, 'w').write(s)
print("已注入 panic 转储逻辑")
