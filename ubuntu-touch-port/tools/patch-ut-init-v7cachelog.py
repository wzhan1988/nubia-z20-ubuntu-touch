#!/usr/bin/env python3
"""v7: 把日志通道从"靠 panic 取 RAM"改成"实时落盘到 cache 分区"。

背景: v6 的 sysrq 看门狗在真机上 5 分钟没产生 900e，说明后台定时器不可靠，
      不能再依赖"崩溃才能取证"。
v7 做法(基于 v6):
  1. /dev、/sys、/proc 就绪后，用 mknod 造 /dev/block/sda7 (8:7 = cache, 256MiB,
     已验证 size=524288 扇区)，用 dd conv=fsync 把 /run/nxlog 每秒镜像到 cache 起始 2MB;
  2. 后台 `cat /dev/kmsg >> /run/nxlog` —— 从 ring buffer 开头读，内核 + systemd
     的全部输出都会落盘(不依赖 panic、不依赖 900e);
  3. /init 每个关键阶段用 nxlog 打时间戳标记(S1/S2/S3/S4/S5)，mount_userdata
     前后的返回码也记下来 —— 可直接判断卡在哪一步;
  4. 看门狗从 90s 改成 300s，只作为附加通道，并记录 arm/触发情况。
"""
import sys

src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()
n = 0


def rep(old, new, tag):
    global s, n
    if old not in s:
        sys.exit("ERROR anchor [%s] not found" % tag)
    if s.count(old) != 1:
        sys.exit("ERROR anchor [%s] not unique (%d)" % (tag, s.count(old)))
    s = s.replace(old, new, 1)
    n += 1


V7_BLOCK = '''	mount -t proc none /proc

	# === NX627J v7: persistent boot log on cache partition (sda7 = 8:7, 256MiB) ===
	# 不依赖 panic/900e: 每秒把 /run/nxlog 落盘到 cache 起始 2MB, 断电后可用 EDL 读回。
	_NX_DEV=""
	if [ "$(cat /sys/class/block/sda7/size 2>/dev/null)" = "524288" ]; then
		mknod -m 660 /dev/block/sda7 b 8 7 2>/dev/null || true
		[ -b /dev/block/sda7 ] && _NX_DEV=/dev/block/sda7
	fi
	_NX_LOG=/run/nxlog
	nxlog() {
		echo "NXV7 $1" >> "$_NX_LOG" 2>/dev/null
		echo "NXV7 $1" > /dev/kmsg 2>/dev/null
	}
	if [ -n "$_NX_DEV" ]; then
		printf 'NX7LOG1 v7 cache-log channel\\n' > "$_NX_LOG" 2>/dev/null
		dd if="$_NX_LOG" of="$_NX_DEV" bs=4096 count=1 conv=notrunc,fsync 2>/dev/null
		( cat /dev/kmsg >> "$_NX_LOG" 2>/dev/null ) &
		( while : ; do dd if="$_NX_LOG" of="$_NX_DEV" bs=4096 count=512 conv=notrunc,fsync 2>/dev/null; sleep 1; done ) &
		nxlog "S1 dev+sys+proc ready cache=$_NX_DEV kmsg_mirror+flusher started uptime=$(cut -d' ' -f1 /proc/uptime 2>/dev/null)"
		nxlog "S1 sda7size=$(cat /sys/class/block/sda7/size 2>/dev/null) root=$(cut -d' ' -f2 /proc/mounts 2>/dev/null | head -1)"
	else
		echo "NX627J v7: cache partition not found, log channel disabled" > /dev/kmsg 2>/dev/null
	fi
'''

# 1) 在 mount proc 之后插入 v7 日志通道块(替换掉原来的 mount proc 行)
rep('\tmount -t proc none /proc\n', V7_BLOCK, 'v7 log channel')

# 2) 看门狗 90s -> 300s, 并把 arm/触发写进日志
rep('\t( sleep 90; echo 1 >/proc/sys/kernel/sysrq 2>/dev/null; '
    'echo c >/proc/sysrq-trigger 2>/dev/null ) &\n'
    '\techo "V6WATCHDOG: armed (90s -> sysrq crash)" >/dev/kmsg 2>/dev/null || true\n',
    '\t# === NX627J v7: watchdog (300s) 只作附加通道, 主通道是 cache 落盘 ===\n'
    '\t( sleep 300; nxlog "W1 watchdog fired, sysrq crash"; '
    'echo 1 >/proc/sys/kernel/sysrq 2>/dev/null; '
    'echo c >/proc/sysrq-trigger 2>/dev/null ) &\n'
    '\tnxlog "S2 watchdog armed (300s)"\n',
    'watchdog 300s')

# 3) jumpercable 标记
rep('\ttouch /dev/.halium_jumpercable\n',
    '\tnxlog "S2b first-stage, touching .halium_jumpercable"\n'
    '\ttouch /dev/.halium_jumpercable\n',
    'jumpercable touch')

# 4) mount_userdata 前后打点 + 返回码
rep('\tmount_userdata\n',
    '\tnxlog "S3 mount_userdata begin uptime=$(cut -d\' \' -f1 /proc/uptime 2>/dev/null)"\n'
    '\tmount_userdata\n'
    '\t_nx_rc=$?\n'
    '\tnxlog "S3 mount_userdata rc=$_nx_rc uptime=$(cut -d\' \' -f1 /proc/uptime 2>/dev/null)"\n',
    'mount_userdata')

# 5) bind mounts 前后打点
rep('\tprocess_bind_mounts\n',
    '\tnxlog "S4 process_bind_mounts begin"\n'
    '\tprocess_bind_mounts\n'
    '\tnxlog "S4 process_bind_mounts rc=$? uptime=$(cut -d\' \' -f1 /proc/uptime 2>/dev/null)"\n',
    'process_bind_mounts')

# 6) exec 前最后一跳
rep('\nexec /sbin/init $@',
    '\n'
    '# === NX627J v7: 最后一跳前落盘 ===\n'
    'if [ -n "$_NX_DEV" ]; then\n'
    '\techo "NXV7 S5 exec /sbin/init at uptime=$(cut -d\' \' -f1 /proc/uptime 2>/dev/null)" >> "$_NX_LOG" 2>/dev/null\n'
    '\tdd if="$_NX_LOG" of="$_NX_DEV" bs=4096 count=512 conv=notrunc,fsync 2>/dev/null\n'
    'fi\n'
    'exec /sbin/init $@',
    'exec sbin/init')

open(dst, "w").write(s)
print("v7 patched: anchors=%d bytes %d -> %d" % (n, len(open(src).read()), len(s)))
