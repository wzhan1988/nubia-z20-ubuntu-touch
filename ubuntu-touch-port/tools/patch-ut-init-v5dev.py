#!/usr/bin/env python3
"""v5: 原厂 stock kernel 无 CONFIG_DEVTMPFS -> 在 system /init 里用 tmpfs+mknod
手工建立 /dev 关键节点, 替代 devtmpfs。基于 v2(kmsg guard + userdata fallback + fstab 非致命)。

铁证: 900e kmsg "request_module fs-devtmpfs succeeded, but still no fs?" (原厂内核无 devtmpfs)
      UT 内核虽有 devtmpfs 但 cam_icp 驱动在 NX627J oops, 故必须回原厂内核。
"""
import sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read(); n = 0

def rep(old, new, tag):
    global s, n
    if old not in s:
        sys.exit("ERROR anchor [%s] not found" % tag)
    s = s.replace(old, new, 1); n += 1

# 1) export PATH 之后插入 tmpfs+mknod 建 /dev (若 /dev/kmsg 已存在=devtmpfs 正常则跳过)
rep('\texport PATH=/bin:/usr/bin:/sbin:/usr/sbin\n',
    '\texport PATH=/bin:/usr/bin:/sbin:/usr/sbin\n'
    '\n'
    '\t# === NX627J v5: stock kernel has NO devtmpfs -> build /dev via tmpfs+mknod ===\n'
    '\t# evidence: kmsg "request_module fs-devtmpfs succeeded, but still no fs?"\n'
    '\tif [ ! -e /dev/kmsg ]; then\n'
    '\t\tmount -t tmpfs -o mode=0755,size=64M tmpfs /dev 2>/dev/null || true\n'
    '\t\tmkdir -p /dev/pts /dev/block /dev/shm 2>/dev/null || true\n'
    '\t\tmknod -m 600 /dev/kmsg    c 1 11 2>/dev/null || true\n'
    '\t\tmknod -m 666 /dev/null    c 1 3  2>/dev/null || true\n'
    '\t\tmknod -m 666 /dev/zero    c 1 5  2>/dev/null || true\n'
    '\t\tmknod -m 666 /dev/full    c 1 7  2>/dev/null || true\n'
    '\t\tmknod -m 666 /dev/random  c 1 8  2>/dev/null || true\n'
    '\t\tmknod -m 666 /dev/urandom c 1 9  2>/dev/null || true\n'
    '\t\tmknod -m 666 /dev/tty     c 5 0  2>/dev/null || true\n'
    '\t\tmknod -m 600 /dev/console c 5 1  2>/dev/null || true\n'
    '\t\tmknod -m 666 /dev/ptmx    c 5 2  2>/dev/null || true\n'
    '\t\tmknod -m 660 /dev/block/sda8  b 8 8  2>/dev/null || true\n'
    '\t\tmknod -m 660 /dev/block/sda13 b 8 13 2>/dev/null || true\n'
    '\tfi\n',
    'build-dev')

# 2) devtmpfs 挂载失败不致命
rep('\tmount -t devtmpfs devtmpfs /dev\n',
    '\tmount -t devtmpfs devtmpfs /dev 2>/dev/null || true\n',
    'devtmpfs-nonfatal')

open(dst, "w").write(s)
print("v5 patched: anchors=%d bytes %d -> %d" % (n, len(open(src).read()), len(s)))
