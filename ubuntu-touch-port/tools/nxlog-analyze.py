#!/usr/bin/env python3
"""
分析 EDL 读回的 cache 分区镜像里的两类持久日志（NX627J K18 / ramdisk nxlog v9）。

  偏移 0        : ramdisk 侧 NXL 文本（阶段标记 + 周期性完整 dmesg）
  4 MiB 起      : 内核侧 NXK 快照，每槽 512 KiB，头格式
                  "\n===NXK <tag> slot=<n> kmsg=<bytes>===\n" + kmsg 文本

用法: python3 tools/nxlog-analyze.py <cache镜像> [--last N]
退出码: 0 = 两类日志都解析完（不代表启动成功）
"""
import re
import sys

NXK_BASE = 0x400000
NXK_SLOT = 0x80000
KEY = re.compile(r"NXK|NX627J|initrd:|initramfs|Run /|EXT4|Mounted root|Freezing|RAMDISK|skip_initramfs|"
                 r"Kernel command line|Linux version|Failed|panic|Watchdog|watchdog|sysrq|reboot|UFS|ufshcd|sda|"
                 r"devtmpfs|apparmor|AppArmor|SELinux|selinux|run-init|systemd|random:|journald|udevd|urandom|"
                 r"Unpacking|Trying to unpack|rootfs image", re.I)


def nz(b):
    """截到第一段连续 NUL 之前。"""
    z = b.find(b"\x00" * 16)
    return b if z < 0 else b[:z]


def ramdisk_part(d):
    head = nz(d[:NXK_BASE]).decode("utf-8", "replace")
    lines = [l for l in head.split("\n")]
    marks = [l for l in lines if "NXL " in l]
    print("================ ramdisk NXL（偏移 0）================")
    print("文本长度 %d 字节, NXL 标记 %d 条" % (len(head), len(marks)))
    for l in marks:
        print("  ", l.strip()[:240])
    if not marks:
        print("  !! 没有任何 NXL 标记 => ramdisk /init 没有执行到日志块（内核没跑起来、没执行 /init，或 sda7 不可写）")
    return head


def kernel_part(d, last_n):
    print("================ 内核 NXK（4 MiB 起，512 KiB/槽）================")
    found = 0
    foreign = 0
    last_txt = ""
    for i in range(32):
        off = NXK_BASE + i * NXK_SLOT
        if off + NXK_SLOT > len(d):
            break
        raw = d[off:off + NXK_SLOT]
        if not raw.strip(b"\x00"):
            continue
        m = re.match(rb"\s*===NXK (.*?) slot=(\d+) kmsg=(\d+)===\n", raw)
        if not m:
            # cache 原有 ext4 里的旧数据（如 Android last_kmsg）也会落在这里，只提示一次
            foreign += 1
            if foreign == 1:
                print("  （%d 号槽有非 NXK 数据，疑为 cache 原有内容: %r）" % (i, raw[:60]))
            continue
        found += 1
        tag, slot, klen = m.group(1).decode(), int(m.group(2)), int(m.group(3))
        txt = nz(raw[m.end():m.end() + klen]).decode("utf-8", "replace")
        last_txt = txt
        lines = [l for l in txt.split("\n") if l.strip()]
        print("\n---- 槽 %d  tag=%s  kmsg=%d 字节 / %d 行 ----" % (i, tag, klen, len(lines)))
        key = [l for l in lines if KEY.search(l)]
        for l in key[-40:]:
            print("   * " + l[:220])
    if not found:
        print("  !! 4 MiB 起没有任何 NXK 快照")
        blank = not d[NXK_BASE:NXK_BASE + 16 * NXK_SLOT].strip(b"\x00")
        print("     4–12 MiB %s" % ("全零 => 内核 nxk_dump 从未成功写盘（内核没到 M1，或 devtmpfs/sda7 不可用）" if blank else "有非零数据但格式不符"))
        return
    lines = [l for l in last_txt.split("\n") if l.strip()]
    print("\n---- 最后一个快照的尾部 %d 行 ----" % last_n)
    for l in lines[-last_n:]:
        print("   | " + l[:220])


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    last_n = 60
    if "--last" in sys.argv:
        last_n = int(sys.argv[sys.argv.index("--last") + 1])
    d = open(sys.argv[1], "rb").read()
    print("镜像 %s: %d 字节 (%.1f MiB)" % (sys.argv[1], len(d), len(d) / 1048576))
    ramdisk_part(d)
    print()
    kernel_part(d, last_n)


if __name__ == "__main__":
    main()
