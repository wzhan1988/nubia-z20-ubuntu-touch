#!/usr/bin/env python3
"""UT jumpercable /init 的 NX627J system-as-root v2 定点修复。
输入 原始 /init, 输出 v2。基于 900e dump 铁证:
  - 真实 kmsg: Mounted root readonly on 8:8 -> Freeing unused -> Attempted to kill
    init exitcode=0x200, 无任何 init 输出 => PID1 在 exec 1>/dev/kmsg 处 exit(2)
  - VM 复现: dash exec 重定向到不存在路径必 exit(2); 加 -w 保护则存活
修复:
  1) exec 1>/dev/kmsg 加 -w 存在性保护(没有 kmsg 就不重定向, 不杀 PID1)
  2) mount_userdata 里 udev 前 by-partlabel 不可用时 fallback 到 UFS 节点
  3) fstab bind 失败改非致命告警(rootfs ro 时 bind 会失败, 不该杀 PID1)
"""
import sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read(); orig = s

# Fix 1: exec kmsg 重定向加保护
old1 = '\t# Put all of this script\'s output into /dev/kmsg\n\texec 1>/dev/kmsg 2>&1\n'
new1 = ('\t# === NX627J fix v2.1: guard kmsg redirect (system-as-root /dev may be empty/ro) ===\n'
        '\t# dash exits(2) if exec redirection target is missing -> "Attempted to kill init!\n'
        '\t# exitcode=0x200" + 900e. Only redirect when /dev/kmsg is writable.\n'
        '\tif [ -w /dev/kmsg ]; then\n'
        '\t\texec 1>/dev/kmsg 2>&1\n'
        '\tfi\n')
if old1 not in s: sys.exit("ERROR fix1 anchor not found")
s = s.replace(old1, new1, 1)

# Fix 2: userdata fallback
old2 = ('\tif [ -z "$path" ]; then\n'
        '\t\techo "Couldn\'t find data partition."\n'
        '\t\treturn 1\n'
        '\tfi\n')
new2 = ('\t# === NX627J fix v2.2: UFS fallback (udev by-partlabel unavailable early) ===\n'
        '\tif [ -z "$path" ] || [ ! -e "$path" ]; then\n'
        '\t\tfor _d in /dev/block/sda13 /dev/block/mmcblk0p13 /dev/block/by-name/userdata; do\n'
        '\t\t\t[ -e "$_d" ] && { path="$_d"; break; }\n'
        '\t\tdone\n'
        '\tfi\n'
        '\tif [ -z "$path" ] || [ ! -e "$path" ]; then\n'
        '\t\techo "Couldn\'t find data partition."\n'
        '\t\treturn 1\n'
        '\tfi\n')
if old2 not in s: sys.exit("ERROR fix2 anchor not found")
s = s.replace(old2, new2, 1)

# Fix 3: fstab bind 非致命
old3 = '\tmount -o bind /run/image.fstab $FSTAB ||halium_panic "Could not bind-mount fstab"\n'
new3 = ('\t# === NX627J fix v2.3: ro-root fstab bind failure must not kill PID1 ===\n'
        '\tmount -o bind /run/image.fstab $FSTAB 2>/dev/null || echo "WARNING: fstab bind failed (ro root), continuing"\n')
if old3 not in s: sys.exit("ERROR fix3 anchor not found")
s = s.replace(old3, new3, 1)

open(dst, "w").write(s)
print("patched v2: %d -> %d bytes; 3 fixes applied" % (len(orig), len(s)))
