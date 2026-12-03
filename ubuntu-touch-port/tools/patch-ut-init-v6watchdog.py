#!/usr/bin/env python3
"""v6 取证: 基于 v5, 在 /init 挂 proc 之后启动后台看门狗, 90s 后 sysrq crash
强制产生 900e, 以便 memorydump 取出 90s 内完整 kmsg(含 /init 各步 echo + systemd 日志)。
目的: 定位"卡 nubia logo 但没崩"的具体卡点。
"""
import sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read(); n = 0

def rep(old, new, tag):
    global s, n
    if old not in s:
        sys.exit("ERROR anchor [%s] not found" % tag)
    s = s.replace(old, new, 1); n += 1

rep('\tmount -t proc none /proc\n',
    '\tmount -t proc none /proc\n'
    '\n'
    '\t# === NX627J v6: watchdog -> sysrq crash in 90s, capture full kmsg via 900e ===\n'
    '\t( sleep 90; echo 1 >/proc/sys/kernel/sysrq 2>/dev/null; '
    'echo c >/proc/sysrq-trigger 2>/dev/null ) &\n'
    '\techo "V6WATCHDOG: armed (90s -> sysrq crash)" >/dev/kmsg 2>/dev/null || true\n',
    'watchdog')

open(dst, "w").write(s)
print("v6 patched: anchors=%d bytes %d -> %d" % (n, len(open(src).read()), len(s)))
