#!/usr/bin/env python3
"""把 halium initramfs 的所有日志重定向到 /bootlog.txt（供 nx627j-hook 镜像到 cache）。

用法: patch-halium-log.py <解包后的 initramfs 根目录>
"""
import sys
import os

root = sys.argv[1]


def patch(rel, pairs, required=True):
    p = os.path.join(root, rel)
    if not os.path.exists(p):
        if required:
            raise SystemExit("缺少文件: %s" % p)
        return
    s = open(p, encoding="utf-8", errors="surrogateescape").read()
    orig = s
    for old, new in pairs:
        if old not in s:
            print("  [跳过] %s 中未找到: %r" % (rel, old[:60]))
            continue
        s = s.replace(old, new)
        print("  [OK] %s: %r" % (rel, old[:50]))
    if s != orig:
        open(p, "w", encoding="utf-8", errors="surrogateescape").write(s)


# 1) 顶层 init：debug 模式下原本写 /run/initramfs/initramfs.debug 或 /dev/kmsg
patch("init", [
    ("exec >/run/initramfs/initramfs.debug 2>&1", "exec >>/bootlog.txt 2>&1"),
    ("exec >/dev/kmsg 2>&1", "exec >>/bootlog.txt 2>&1"),
])

# 2) halium 脚本：mountroot 里 exec &>/dev/kmsg，会盖掉我们的重定向
patch("scripts/halium", [
    ("exec &>/dev/kmsg", "exec &>>/bootlog.txt 2>&1"),
    ('echo "initrd: $1" >/dev/kmsg || true',
     'echo "initrd: $1" >>/bootlog.txt 2>/dev/null || true\n'
     '\techo "initrd: $1" >/dev/kmsg 2>/dev/null || true'),
])

# 3) panic()：把原因写入日志，并立即镜像一次
patch("scripts/functions", [
    ('\techo "$@"\n\t# Disallow console access',
     '\techo "$@" >>/bootlog.txt 2>&1\n'
     '\tcommand -v _nx_mirror >/dev/null 2>&1 && _nx_mirror\n'
     '\techo "$@"\n\t# Disallow console access'),
])

print("补丁完成")
