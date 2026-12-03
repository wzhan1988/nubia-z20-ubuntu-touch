#!/usr/bin/env python3
"""给 jumpercable 的 first-stage init 注入后台看门狗，用于判断 systemd 是否真的起来了。

用法: patch-jumpercable-init.py <路径到 /init.jumpercable>
"""
import sys

path = sys.argv[1]
s = open(path).read()

WATCHDOG = r'''
# --- NX627J 调试：后台看门狗，把「系统是否存活」写进日志 ---
(
	_WLOG="${NXLOG:-/dev/null}"
	sleep 15
	{
		echo ""
		echo "### [watchdog 15s] 系统仍存活（15 秒内没有重启）"
		echo "### uptime: $(cat /proc/uptime 2>/dev/null)"
		echo "--- /proc/1/cmdline:"
		tr '\0' ' ' < /proc/1/cmdline 2>/dev/null; echo
		echo "--- ps:"
		ps 2>/dev/null | head -25
		echo "--- mounts:"
		cat /proc/mounts 2>/dev/null | head -40
		echo "--- /userdata 内容:"
		ls -a /userdata 2>/dev/null | head -12
		echo "--- /run 内容:"
		ls -a /run 2>/dev/null | head -12
	} >> "$_WLOG" 2>&1
	sleep 45
	{
		echo "### [watchdog 60s] 系统仍存活"
		echo "### uptime: $(cat /proc/uptime 2>/dev/null)"
		echo "--- ps:"
		ps 2>/dev/null | head -25
	} >> "$_WLOG" 2>&1
) &

# Execute actual init now
exec /sbin/init $@
'''

old = "# Execute actual init now\nexec /sbin/init $@\n"
if old not in s:
    print("ERROR: 未找到 exec /sbin/init 锚点", file=sys.stderr)
    sys.exit(1)

s = s.replace(old, WATCHDOG, 1)
open(path, "w").write(s)
print("已注入 watchdog，文件长度", len(s))
