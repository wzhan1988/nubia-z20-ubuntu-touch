#!/usr/bin/env python3
"""定点修复 UT jumpercable /init 在 NX627J(system-as-root, ro根, UFS) 下的三处致命问题。
输入:  /tmp/init.orig  (从 system 镜像 /init 提取)
输出:  /tmp/init.fixed
修复:
  1) exec 1>/dev/kmsg 在 devtmpfs 挂载前 -> 重定向失败 -> PID1 exit(2) -> 900e
     把 devtmpfs 挂载 + mknod /dev/kmsg 提前到重定向之前
  2) mount_userdata 找不到 userdata (udev 前 by-partlabel 不可用)
     加 UFS 设备节点 fallback (/dev/block/sda13 等)
  3) process_bind_mounts 的 fstab bind 失败 -> halium_panic -> PID1 exit
     改为非致命告警, 继续走 systemd
"""
import sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()
orig = s

# --- Fix 1: 把 devtmpfs 挂载提前到 exec 重定向之前 ---
old1 = '''\t# Put all of this script's output into /dev/kmsg
\texec 1>/dev/kmsg 2>&1

\techo "<< Ubuntu Touch first stage init >>"

\t# Mount a tmpfs in /run of rootfs to put the future image.fstab
\tmount -o rw,nosuid,noexec,relatime,mode=755 -t tmpfs tmpfs /run
\tmount -t devtmpfs devtmpfs /dev
'''
new1 = '''\t# === NX627J fix 1: mount devtmpfs FIRST so /dev/kmsg exists before redirect ===
\tmount -t devtmpfs devtmpfs /dev 2>/dev/null || true
\t[ -e /dev/kmsg ] || mknod -m 600 /dev/kmsg c 1 11 2>/dev/null || true

\t# Put all of this script's output into /dev/kmsg
\texec 1>/dev/kmsg 2>&1

\techo "<< Ubuntu Touch first stage init >>"

\t# Mount a tmpfs in /run of rootfs to put the future image.fstab
\tmount -o rw,nosuid,noexec,relatime,mode=755 -t tmpfs tmpfs /run
'''
if old1 not in s:
    sys.exit("ERROR fix1: anchor not found")
s = s.replace(old1, new1, 1)

# --- Fix 2: userdata fallback ---
old2 = '''\tif [ -z "$path" ]; then
\t\techo "Couldn't find data partition."
\t\treturn 1
\tfi
'''
new2 = '''\t# === NX627J fix 2: UFS fallback (udev by-partlabel unavailable at first stage) ===
\tif [ -z "$path" ] || [ ! -e "$path" ]; then
\t\tfor _d in /dev/block/sda13 /dev/block/mmcblk0p13 /dev/block/by-name/userdata; do
\t\t\t[ -e "$_d" ] && { path="$_d"; break; }
\t\tdone
\tfi

\tif [ -z "$path" ] || [ ! -e "$path" ]; then
\t\techo "Couldn't find data partition."
\t\treturn 1
\tfi
'''
if old2 not in s:
    sys.exit("ERROR fix2: anchor not found")
s = s.replace(old2, new2, 1)

# --- Fix 3: fstab bind 非致命 ---
old3 = '\tmount -o bind /run/image.fstab $FSTAB ||halium_panic "Could not bind-mount fstab"\n'
new3 = '''\t# === NX627J fix 3: never kill PID1 over ro-root fstab bind (early halium_panic) ===
\tmount -o bind /run/image.fstab $FSTAB 2>/dev/null || echo "WARNING: fstab bind failed (ro root), continuing"
'''
if old3 not in s:
    sys.exit("ERROR fix3: anchor not found")
s = s.replace(old3, new3, 1)

open(dst, "w").write(s)
print("patched: %d -> %d bytes; 3 fixes applied" % (len(orig), len(s)))
